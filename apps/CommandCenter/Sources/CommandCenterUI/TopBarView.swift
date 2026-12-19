import SwiftUI

public struct TopBarView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 8) {
                Color.clear
                    .frame(width: 68, height: 1)

                iconButton(
                    id: "sidebar",
                    systemImage: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    isActive: store.sidebarVisible
                ) {
                    store.toggleSidebar()
                }

                Text(store.activeSection.rawValue)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.fgColor.opacity(0.92))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .allowsHitTesting(false)

                Spacer(minLength: 10)

                // Center pill search field
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.grey2Color)

                    SearchTextField(
                        text: $store.searchQuery,
                        placeholder: "Search processes, PID, subsystem, logs…",
                        theme: theme,
                        focusTrigger: store.searchFocusTrigger
                    )
                    .frame(width: 240, height: 18)

                    if !store.searchQuery.isEmpty {
                        Button {
                            store.searchQuery = ""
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
                    RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                        .fill(theme.bg1Color.opacity(0.9))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                Spacer(minLength: 10)

                // Right cluster: Live/Pause pill + Inspector toggle + Refresh
                HStack(spacing: 2) {
                    Button {
                        store.toggleLiveSampling()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(store.isLiveSampling ? theme.greenColor : theme.yellowColor)
                                .frame(width: 6.5, height: 6.5)
                            Text(store.isLiveSampling ? "Live · 1s" : "Paused")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(theme.fgColor.opacity(0.9))
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(store.hoveredID == "top-live" ? theme.bg2Color.opacity(0.9) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Pause / Resume Live Sampling (⌘P)")
                    .onHover { h in
                        if h { store.hoveredID = "top-live" } else if store.hoveredID == "top-live" { store.hoveredID = nil }
                    }

                    Rectangle()
                        .fill(theme.dividerColor)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 2)

                    iconButton(
                        id: "inspector",
                        systemImage: "sidebar.right",
                        tooltip: "Toggle Process Inspector",
                        isActive: store.activeSection == .processes && store.inspectorVisible
                    ) {
                        if store.activeSection != .processes {
                            store.activeSection = .processes
                            store.inspectorVisible = true
                        } else {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.inspectorVisible.toggle()
                            }
                        }
                    }

                    iconButton(
                        id: "refresh",
                        systemImage: "arrow.clockwise",
                        tooltip: "Sample Now (⌘R)"
                    ) {
                        store.refreshNow()
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                        .fill(theme.bg1Color.opacity(0.9))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )
                .padding(.trailing, 10)
            }
        }
        .frame(height: CCDesign.toolbarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)
        }
    }

    private func iconButton(
        id: String,
        systemImage: String,
        tooltip: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = store.hoveredID == "top-\(id)"
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isActive ? theme.accentColor : theme.fgColor.opacity(0.88))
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
        .help(tooltip)
        .onHover { h in
            if h { store.hoveredID = "top-\(id)" } else if store.hoveredID == "top-\(id)" { store.hoveredID = nil }
        }
    }
}
