import SwiftUI

public struct TopBarView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        DotfilesTopBar(theme: theme) {
            TopBarIconButton(
                systemImage: "sidebar.left",
                tooltip: "Toggle Sidebar (⌥⌘S)",
                accessibilityLabel: "Toggle sidebar",
                isActive: store.sidebarVisible,
                theme: theme
            ) {
                DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.16)) {
                    store.sidebarVisible.toggle()
                }
            }

            Text(store.activeSection.rawValue)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.fgOnBgDimColor)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .allowsHitTesting(false)
        } center: {
            DotfilesSearchContainer(
                text: $store.searchQuery,
                placeholder: "Search processes, PID, subsystem, logs…",
                theme: theme,
                focusTrigger: store.searchFocusTrigger
            )
            .frame(minWidth: 140, idealWidth: 240, maxWidth: 280)
        } trailing: {
            HStack(spacing: 3) {
                TopBarLiveButton(
                    isLiveSampling: store.isLiveSampling,
                    theme: theme
                ) {
                    store.toggleLiveSampling()
                }

                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 2)

                TopBarIconButton(
                    systemImage: "sidebar.right",
                    tooltip: "Toggle Process Inspector",
                    accessibilityLabel: "Toggle process inspector",
                    isActive: store.activeSection == .processes && store.inspectorVisible,
                    theme: theme
                ) {
                    if store.activeSection != .processes {
                        store.activeSection = .processes
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.15)) {
                            store.inspectorVisible = true
                        }
                    } else {
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.15)) {
                            store.inspectorVisible.toggle()
                        }
                    }
                }

                TopBarIconButton(
                    systemImage: "arrow.clockwise",
                    tooltip: "Sample Now (⌘R)",
                    accessibilityLabel: "Sample now",
                    theme: theme
                ) {
                    store.refreshNow()
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .fill(theme.bg1Color.opacity(0.9))
            )
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
        }
    }
}

private struct TopBarLiveButton: View {
    let isLiveSampling: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        let dotColor = theme.statusForegroundColor(for: isLiveSampling ? .green : .yellow)
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                Text(isLiveSampling ? "Live · 1s" : "Paused")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: DotfilesDesignTokens.toolbarIconHitSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 5,
                hoverTint: theme.bg2Color.opacity(0.9)
            )
        )
        .help("Pause / Resume Live Sampling (⌘P)")
        .accessibilityLabel(isLiveSampling ? "Live sampling active, 1 second interval" : "Live sampling paused")
        .accessibilityHint("Toggles live telemetry, log streaming, and speed test updates")
    }
}

private struct TopBarIconButton: View {
    let systemImage: String
    let tooltip: String
    let accessibilityLabel: String
    var isActive: Bool = false
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isActive ? theme.accentForegroundColor : theme.fgOnBgDimColor)
                .frame(
                    minWidth: DotfilesDesignTokens.toolbarIconHitSize.width,
                    minHeight: DotfilesDesignTokens.toolbarIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isActive ? theme.accentColor.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 5,
                hoverTint: isActive ? nil : theme.bg2Color.opacity(0.9)
            )
        )
        .help(tooltip)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isActive ? "Active" : "")
    }
}
