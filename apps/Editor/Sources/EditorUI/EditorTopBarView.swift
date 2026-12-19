import EditorCore
import SwiftUI

public struct EditorTopBarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let activeTab = store.activePane.activeTab
        let canZoom = store.panes.count > 1

        ZStack {
            EditorWindowDragArea()

            HStack(spacing: 8) {
                Color.clear.frame(width: 68, height: 1)

                iconButton(id: "sidebar", systemImage: "sidebar.left", tooltip: "Toggle Sidebar (⌥⌘S)", isActive: store.sidebarVisible) {
                    store.toggleSidebar()
                }

                HStack(spacing: 5) {
                    Text(activeTab.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.fgColor.opacity(0.9))
                        .lineLimit(1)
                    if activeTab.isDirty {
                        Circle().fill(theme.orangeColor).frame(width: 6, height: 6)
                    }
                }
                .padding(.horizontal, 4)
                .allowsHitTesting(false)

                Spacer(minLength: 10)

                // Center Search & optional Replace controls
                HStack(spacing: 5) {
                    // Search box
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.grey2Color)

                        EditorSearchField(
                            text: $store.searchQuery,
                            placeholder: "Search",
                            theme: theme,
                            focusTrigger: store.searchFocusTrigger,
                            onSubmit: { store.findNext() }
                        )
                        .frame(width: store.isReplaceVisible ? 120 : 150, height: 18)

                        if !store.searchQuery.isEmpty {
                            if activeTab.searchMatchCount > 0 {
                                let displayIdx = ((activeTab.activeSearchMatchIndex % activeTab.searchMatchCount) + activeTab.searchMatchCount) % activeTab.searchMatchCount
                                Text("\(displayIdx + 1)/\(activeTab.searchMatchCount)")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(theme.grey2Color)
                            }
                            Button { store.findPrevious() } label: {
                                Image(systemName: "chevron.up").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(theme.grey2Color)
                            }.buttonStyle(.plain)
                            Button { store.findNext() } label: {
                                Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(theme.grey2Color)
                            }.buttonStyle(.plain)
                            Button { store.searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(theme.grey2Color)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.bg1Color.opacity(0.85)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.bg3Color.opacity(0.65), lineWidth: 1))

                    // Toggle Search & Replace button
                    iconButton(
                        id: "replace-toggle",
                        systemImage: "arrow.2.squarepath",
                        tooltip: store.isReplaceVisible ? "Hide Search & Replace (⌥⌘F)" : "Search & Replace (⌥⌘F)",
                        isActive: store.isReplaceVisible
                    ) {
                        store.toggleReplace()
                    }

                    // Expandable Replace box with Replace & Replace All
                    if store.isReplaceVisible {
                        let canReplace = !store.searchQuery.isEmpty && activeTab.searchMatchCount > 0

                        HStack(spacing: 5) {
                            EditorSearchField(
                                text: $store.replaceQuery,
                                placeholder: "Replace",
                                theme: theme,
                                focusTrigger: store.replaceFocusTrigger,
                                onSubmit: { store.replaceCurrentMatch() },
                                onCancel: {
                                    if !store.replaceQuery.isEmpty {
                                        store.replaceQuery = ""
                                    } else {
                                        store.toggleReplace()
                                    }
                                }
                            )
                            .frame(width: 115, height: 18)

                            if !store.replaceQuery.isEmpty {
                                Button { store.replaceQuery = "" } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(theme.grey2Color)
                                }.buttonStyle(.plain)
                            }

                            Rectangle().fill(theme.bg3Color.opacity(0.65)).frame(width: 1, height: 14).padding(.horizontal, 1)

                            let isHoverOne = (store.hoveredTopBarButton == "replace-one") && canReplace
                            let isHoverAll = (store.hoveredTopBarButton == "replace-all") && canReplace

                            Button {
                                store.replaceCurrentMatch()
                            } label: {
                                Image(systemName: "repeat.1")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(canReplace ? theme.fgColor : theme.greyColor.opacity(0.45))
                                    .frame(width: 22, height: 19)
                                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(canReplace ? (isHoverOne ? theme.bg3Color.opacity(0.95) : theme.bg2Color.opacity(0.95)) : Color.clear))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canReplace)
                            .help("Replace Current Match (Return)")
                            .onHover { h in
                                if h { store.hoveredTopBarButton = "replace-one" } else if store.hoveredTopBarButton == "replace-one" { store.hoveredTopBarButton = nil }
                            }

                            Button {
                                store.replaceAllMatches()
                            } label: {
                                Image(systemName: "repeat")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(canReplace ? theme.bgDimColor : theme.greyColor.opacity(0.45))
                                    .frame(width: 22, height: 19)
                                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(canReplace ? (isHoverAll ? theme.accentColor.opacity(0.88) : theme.accentColor) : theme.bg2Color.opacity(0.4)))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canReplace)
                            .help("Replace All Matches")
                            .onHover { h in
                                if h { store.hoveredTopBarButton = "replace-all" } else if store.hoveredTopBarButton == "replace-all" { store.hoveredTopBarButton = nil }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.bg1Color.opacity(0.85)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.accentColor.opacity(0.5), lineWidth: 1))
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                    }
                }

                Spacer(minLength: 10)

                // Layout controls (matching Files top bar)
                HStack(spacing: 2) {
                    iconButton(id: "split-h", systemImage: "rectangle.split.2x1", tooltip: "Split Horizontally (⌘D)") {
                        store.splitActivePane(axis: .horizontal)
                    }
                    iconButton(id: "split-v", systemImage: "rectangle.split.1x2", tooltip: "Split Vertically (⇧⌘D)") {
                        store.splitActivePane(axis: .vertical)
                    }
                    iconButton(id: "quad", systemImage: "rectangle.split.2x2", tooltip: "Quad Pane (⌥⌘4)", isActive: store.panes.count == 4 && !store.isZoomed) {
                        store.activateQuadPane()
                    }
                    Rectangle().fill(theme.bg3Color.opacity(0.75)).frame(width: 1, height: 14).padding(.horizontal, 3)
                    zoomButton(canZoom: canZoom)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.bg1Color.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.bg3Color.opacity(0.7), lineWidth: 1))

                HStack(spacing: 2) {
                    iconButton(id: "wrap", systemImage: "text.word.spacing", tooltip: "Toggle Word Wrap", isActive: store.wordWrap) {
                        store.toggleWordWrap()
                    }
                    iconButton(
                        id: "open-mode",
                        systemImage: store.openFilesInPanes ? "square.split.2x1" : "rectangle.stack",
                        tooltip: store.openFilesInPanes
                            ? "Open Mode: Multi-Pane (single-click switches in pane, double-click opens new pane — click for Tabs mode)"
                            : "Open Mode: Tabs (click for Multi-Pane mode)",
                        isActive: store.openFilesInPanes
                    ) {
                        store.toggleOpenFilesInPanes()
                    }
                    iconButton(id: "save", systemImage: "square.and.arrow.down", tooltip: "Save (⌘S)") {
                        store.saveActiveTab()
                    }
                }
                .padding(.trailing, 10)
            }
        }
        .frame(height: 40)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.bg3Color.opacity(0.5)).frame(height: 1)
        }
    }

    private func iconButton(
        id: String, systemImage: String, tooltip: String,
        isActive: Bool = false, isDisabled: Bool = false, action: @escaping () -> Void
    ) -> some View {
        let isHovered = store.hoveredTopBarButton == id && !isDisabled
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isDisabled ? theme.greyColor.opacity(0.45) : (isActive ? theme.accentColor : theme.fgColor.opacity(0.88)))
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(isActive ? theme.accentColor.opacity(0.16) : (isHovered ? theme.bg2Color.opacity(0.9) : Color.clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(tooltip)
        .onHover { h in
            if h { store.hoveredTopBarButton = id } else if store.hoveredTopBarButton == id { store.hoveredTopBarButton = nil }
        }
    }

    private func zoomButton(canZoom: Bool) -> some View {
        let isZoomed = store.isZoomed
        let isHovered = store.hoveredTopBarButton == "zoom" && canZoom
        return Button { store.toggleZoomActivePane() } label: {
            HStack(spacing: 4) {
                Image(systemName: isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .semibold))
                if isZoomed {
                    Text("Restore").font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(!canZoom ? theme.greyColor.opacity(0.42) : (isZoomed ? theme.bgDimColor : theme.fgColor.opacity(0.9)))
            .padding(.horizontal, isZoomed ? 7 : 6)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(isZoomed ? theme.accentColor : (isHovered ? theme.bg2Color.opacity(0.95) : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canZoom)
        .help(isZoomed ? "Restore Panes (⇧⌘↩)" : "Zoom Active Pane (⇧⌘↩)")
        .onHover { h in
            if h { store.hoveredTopBarButton = "zoom" } else if store.hoveredTopBarButton == "zoom" { store.hoveredTopBarButton = nil }
        }
    }
}
