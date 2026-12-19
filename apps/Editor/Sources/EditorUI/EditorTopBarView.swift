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

        DotfilesTopBar(theme: theme) {
            HStack(spacing: 8) {
                EditorTopBarIconButton(
                    systemImage: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    accessibilityLabel: "Toggle Sidebar",
                    isActive: store.sidebarVisible,
                    theme: theme
                ) {
                    store.toggleSidebar()
                }

                HStack(spacing: 5) {
                    Text(activeTab.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if activeTab.isDirty {
                        Circle()
                            .fill(theme.statusForegroundColor(for: .orange))
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Unsaved changes")
                    }
                    if activeTab.isReadOnly {
                        DotfilesStatusPill("Read-Only", semantic: .red, systemImage: "lock.fill", theme: theme)
                    }
                }
                .padding(.horizontal, 4)
                .help(activeTab.displayPath ?? activeTab.title)
                .allowsHitTesting(false)
            }
        } center: {
            EmptyView()
        } trailing: {
            HStack(spacing: 8) {
                EditorTopBarIconButton(
                    systemImage: "magnifyingglass",
                    tooltip: store.isFindBarVisible ? "Hide Find & Replace (⌘F)" : "Find & Replace (⌘F / ⌥⌘F)",
                    accessibilityLabel: "Toggle Find and Replace",
                    isActive: store.isFindBarVisible,
                    theme: theme
                ) {
                    store.toggleFindBar()
                }

                // Layout controls (matching Files top bar)
                HStack(spacing: 2) {
                    EditorTopBarIconButton(
                        systemImage: "rectangle.split.2x1",
                        tooltip: "Split Horizontally (⌘D)",
                        accessibilityLabel: "Split Horizontally",
                        theme: theme
                    ) {
                        store.splitActivePane(axis: .horizontal)
                    }
                    EditorTopBarIconButton(
                        systemImage: "rectangle.split.1x2",
                        tooltip: "Split Vertically (⇧⌘D)",
                        accessibilityLabel: "Split Vertically",
                        theme: theme
                    ) {
                        store.splitActivePane(axis: .vertical)
                    }
                    EditorTopBarIconButton(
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
                    EditorZoomTopBarButton(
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

                HStack(spacing: 2) {
                    EditorTopBarIconButton(
                        systemImage: "text.word.spacing",
                        tooltip: "Toggle Word Wrap (⌥Z)",
                        accessibilityLabel: "Toggle Word Wrap",
                        isActive: store.wordWrap,
                        theme: theme
                    ) {
                        store.toggleWordWrap()
                    }
                    EditorTopBarIconButton(
                        systemImage: store.openFilesInPanes ? "rectangle.split.3x1" : "rectangle.stack",
                        tooltip: store.openFilesInPanes
                            ? "Open Mode: Multi-Pane (click for Tabs mode)"
                            : "Open Mode: Tabs (click for Multi-Pane mode)",
                        accessibilityLabel: store.openFilesInPanes ? "Open Mode: Multi-Pane" : "Open Mode: Tabs",
                        isActive: store.openFilesInPanes,
                        theme: theme
                    ) {
                        store.toggleOpenFilesInPanes()
                    }
                    EditorTopBarIconButton(
                        systemImage: "square.and.arrow.down",
                        tooltip: activeTab.isLoading
                            ? "Loading document…"
                            : (activeTab.isReadOnly ? "Read-only document cannot be saved" : "Save (⌘S)"),
                        accessibilityLabel: "Save",
                        isDisabled: activeTab.isReadOnly || activeTab.isLoading,
                        theme: theme
                    ) {
                        store.saveActiveTab()
                    }
                }
            }
        }
    }
}

public struct EditorFindBarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let activeTab = store.activePane.activeTab
        let hasMatches = activeTab.searchMatchCount > 0
        let canReplace = !store.searchQuery.isEmpty && hasMatches && !activeTab.isReadOnly && !activeTab.isLoading

        HStack(spacing: 6) {
            DotfilesSearchContainer(
                text: $store.searchQuery,
                placeholder: "Find in file",
                theme: theme,
                focusTrigger: store.searchFocusTrigger,
                onSubmit: { store.findNext() }
            )
            .frame(minWidth: 150, idealWidth: 210, maxWidth: 250)

            if !store.searchQuery.isEmpty {
                if hasMatches {
                    let displayIdx = ((activeTab.activeSearchMatchIndex % activeTab.searchMatchCount) + activeTab.searchMatchCount) % activeTab.searchMatchCount
                    Text("\(displayIdx + 1)/\(activeTab.searchMatchCount)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                } else {
                    Text("0/0 · No matches")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        .lineLimit(1)
                }
            }

            HStack(spacing: 2) {
                EditorInlineIconButton(
                    systemImage: "chevron.up",
                    tooltip: "Previous Match (⇧⌘G)",
                    accessibilityLabel: "Previous match",
                    isDisabled: !hasMatches,
                    theme: theme
                ) {
                    store.findPrevious()
                }
                EditorInlineIconButton(
                    systemImage: "chevron.down",
                    tooltip: "Next Match (⌘G)",
                    accessibilityLabel: "Next match",
                    isDisabled: !hasMatches,
                    theme: theme
                ) {
                    store.findNext()
                }
            }

            Button {
                store.toggleReplace()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.2.squarepath")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Replace")
                }
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, isActive: store.isReplaceVisible))
            .accessibilityLabel(store.isReplaceVisible ? "Hide Replace" : "Show Replace")
            .help(store.isReplaceVisible ? "Hide Replace (⌥⌘F)" : "Show Replace (⌥⌘F)")

            if store.isReplaceVisible {
                EditorReplaceFieldContainer(
                    text: $store.replaceQuery,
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
                .frame(minWidth: 115, idealWidth: 155, maxWidth: 200)

                Button("Replace") {
                    store.replaceCurrentMatch()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(!canReplace)
                .accessibilityLabel("Replace current match")
                .help("Replace Current Match (Return)")

                Button("All") {
                    store.replaceAllMatches()
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                .disabled(!canReplace)
                .accessibilityLabel("Replace all matches")
                .help("Replace All Matches")
            }

            Spacer(minLength: 4)

            EditorInlineIconButton(
                systemImage: "xmark",
                tooltip: "Close Find Bar",
                accessibilityLabel: "Close Find Bar",
                theme: theme
            ) {
                store.closeFindBar()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: DotfilesDesignTokens.subBarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)
        }
    }
}

private struct EditorReplaceFieldContainer: View {
    @Binding var text: String
    let theme: EditorThemePalette
    let focusTrigger: Int
    let onSubmit: () -> Void
    let onCancel: () -> Void

    @StateObject private var focusModel = DotfilesHoverModel()

    var body: some View {
        HStack(spacing: 5) {
            EditorSearchField(
                text: $text,
                placeholder: "Replace with",
                theme: theme,
                focusTrigger: focusTrigger,
                onFocusChange: { focusModel.isFocused = $0 },
                onSubmit: onSubmit,
                onCancel: onCancel
            )
            .frame(height: 18)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear replacement text")
                .help("Clear replacement text")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, text.isEmpty ? 9 : 4)
        .frame(minHeight: 26)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .strokeBorder(
                    focusModel.isFocused ? theme.accentColor : theme.cardBorderColor,
                    lineWidth: focusModel.isFocused ? DotfilesDesignTokens.focusRingWidth : 1
                )
        )
    }
}

private struct EditorTopBarIconButton: View {
    let systemImage: String
    let tooltip: String
    let accessibilityLabel: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    let theme: EditorThemePalette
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

private struct EditorInlineIconButton: View {
    let systemImage: String
    let tooltip: String
    let accessibilityLabel: String
    var isDisabled: Bool = false
    let theme: EditorThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        let hovered = hoverModel.isHovered && !isDisabled
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isDisabled ? theme.fgSubtleColor.opacity(0.45) : (hovered ? theme.fgOnBg1Color : theme.fgMutedColor))
                .frame(
                    minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                    minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(hovered ? theme.bg2Color.opacity(0.9) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(accessibilityLabel)
        .help(tooltip)
        .onHover { hoverModel.isHovered = $0 }
    }
}

private struct EditorZoomTopBarButton: View {
    let isZoomed: Bool
    let canZoom: Bool
    let theme: EditorThemePalette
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
