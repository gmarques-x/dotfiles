import SwiftUI

public struct SidebarView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    monitorSection
                    consoleSection
                    pinnedSection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            // Hardware footer card
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.accentColor)
                    Text(store.hardware.chipName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.fgColor)
                        .lineLimit(1)
                }

                Text(String(format: "%.0f GB · %d Cores", store.hardware.totalMemoryGB, store.hardware.totalCores))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)

                Text("\(store.hardware.osVersionString) · Up \(store.hardware.uptimeString)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.greyColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .fill(theme.bg1Color.opacity(0.9))
            )
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
            .padding(10)
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(width: 1)
                .overlay {
                    Color.clear
                        .frame(width: 8)
                        .contentShape(Rectangle())
                        .background(CursorArea(.resizeLeftRight))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if !store.isResizingSidebar {
                                        store.isResizingSidebar = true
                                        store.sidebarResizeStartWidth = store.sidebarWidth
                                    }
                                    let next = store.sidebarResizeStartWidth + value.translation.width
                                    store.sidebarWidth = min(max(next, 176), 310)
                                }
                                .onEnded { _ in
                                    store.isResizingSidebar = false
                                }
                        )
                }
        }
    }

    private var monitorSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader("MONITOR")
            navRow(.overview, icon: "square.grid.2x2")
            navRow(.processes, icon: "waveform.path.ecg", badge: "\(store.processes.count)")
            navRow(.network, icon: "network", badge: "\(store.sockets.count)")
        }
    }

    private var consoleSection: some View {
        let faultErr = store.faultAndErrorCount
        let crashCount = store.crashLoopAgentCount
        return VStack(alignment: .leading, spacing: 2) {
            sectionHeader("CONSOLE")
            navRow(
                .logs,
                icon: "terminal",
                badge: faultErr > 0 ? "\(faultErr)" : nil,
                badgeColor: faultErr > 0 ? theme.redColor : nil
            )
            navRow(
                .agents,
                icon: "shield.lefthalf.filled",
                badge: crashCount > 0 ? "\(crashCount)!" : "\(store.launchAgents.count)",
                badgeColor: crashCount > 0 ? theme.orangeColor : nil
            )
        }
    }

    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader("PINNED")
            pinnedRow(name: "Core", tag: "Suite", dotColor: theme.greenColor)
            pinnedRow(name: "VPN", tag: store.telemetry.network.vpnInterface ?? "WG", dotColor: theme.aquaColor)
            pinnedRow(name: "Files", tag: "Suite", dotColor: theme.blueColor)
            pinnedRow(name: "Editor", tag: "Suite", dotColor: theme.purpleColor)
            pinnedRow(name: "Ghostty", tag: "Term", dotColor: theme.yellowColor)
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        CCSectionLabel(text, theme: theme)
            .padding(.horizontal, 6)
            .padding(.bottom, 3)
    }

    private func navRow(
        _ section: CommandCenterSection,
        icon: String,
        badge: String? = nil,
        badgeColor: Color? = nil
    ) -> some View {
        let isSelected = store.activeSection == section
        let hoverKey = "nav-\(section.rawValue)"
        let isHovered = store.hoveredID == hoverKey
        return HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isSelected ? theme.accentColor : theme.grey2Color)
                .frame(width: 16)

            Text(section.rawValue)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? theme.fgColor : theme.fgColor.opacity(0.88))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(badgeColor ?? theme.grey2Color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule().fill(badgeColor?.opacity(0.16) ?? theme.bg1Color)
                    )
                    .overlay(
                        Capsule().strokeBorder((badgeColor ?? theme.bg3Color).opacity(badgeColor != nil ? 0.30 : 0.45), lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(
            RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                .fill(isSelected ? theme.accentColor.opacity(0.16) : (isHovered ? theme.bg1Color.opacity(0.9) : Color.clear))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.activeSection = section
        }
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
        }
    }

    private func pinnedRow(name: String, tag: String, dotColor: Color) -> some View {
        let hoverKey = "pin-\(name)"
        let isHovered = store.hoveredID == hoverKey
        return HStack(spacing: 7) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .padding(.horizontal, 4.5)

            Text(name)
                .font(.system(size: 12))
                .foregroundStyle(theme.fgColor.opacity(0.88))
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(tag)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.greyColor)
        }
        .padding(.horizontal, 8)
        .frame(height: 25)
        .background(
            RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                .fill(isHovered ? theme.bg1Color.opacity(0.9) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if let match = store.processes.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                store.inspectProcess(pid: match.pid)
            } else {
                store.viewLogs(for: name)
            }
        }
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
        }
    }
}
