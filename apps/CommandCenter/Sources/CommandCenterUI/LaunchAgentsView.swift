import CommandCenterCore
import SwiftUI

public struct LaunchAgentsView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let agents = store.filteredLaunchAgents

        VStack(spacing: 0) {
            // Unified 40pt Filter Toolbar matching Processes & Live Logs
            CCToolbarBar(theme: theme) {
                HStack(spacing: 6) {
                    ForEach(LaunchAgentFilter.allCases) { filter in
                        let tint: Color = {
                            switch filter {
                            case .all: return theme.accentColor
                            case .running: return theme.greenColor
                            case .crashLoop: return theme.redColor
                            case .stopped: return theme.grey2Color
                            }
                        }()
                        CCFilterChip(
                            store: store,
                            id: "agent-flt-\(filter.rawValue)",
                            title: filter.rawValue,
                            active: store.launchAgentFilter == filter,
                            tint: tint,
                            count: store.launchAgentCount(for: filter),
                            theme: theme
                        ) {
                            store.launchAgentFilter = filter
                        }
                    }
                }

                Spacer()

                Text("\(agents.count) of \(store.launchAgents.count) services")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)
            }

            CCTableHeaderRow(theme: theme) {
                Text("Label").frame(maxWidth: .infinity, alignment: .leading)
                Text("Domain").frame(width: 78, alignment: .leading)
                Text("Status").frame(width: 104, alignment: .leading)
                Text("PID").frame(width: 68, alignment: .trailing)
                Text("Last Exit").frame(width: 74, alignment: .trailing)
                Text("Controls").frame(width: 198, alignment: .trailing)
            }

            if agents.isEmpty {
                Spacer()
                CCEmptyState(
                    systemImage: "shield.lefthalf.filled",
                    title: "No launch agents match the current filter",
                    subtitle: "Try switching status filter or clearing the search box.",
                    theme: theme
                )
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(agents) { agent in
                            agentRow(agent)
                        }
                    }
                }
                .background(theme.bgColor)
            }
        }
        .background(theme.bgColor)
    }

    private func agentRow(_ agent: LaunchAgentEntry) -> some View {
        let statusColor: Color = agent.isCrashLoop ? theme.redColor : (agent.pid != nil ? theme.greenColor : theme.grey2Color)
        let shortName = agent.label.split(separator: ".").last.map(String.init) ?? agent.label
        let hoverKey = "agent-\(agent.id)"
        let isHovered = store.hoveredID == hoverKey

        return HStack(spacing: 8) {
            Text(agent.label)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(agent.domain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.grey2Color)
                .frame(width: 78, alignment: .leading)

            CCStatusPill(agent.status, color: statusColor)
                .frame(width: 104, alignment: .leading)

            Text(agent.pid.map(String.init) ?? "—")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.grey2Color)
                .frame(width: 68, alignment: .trailing)

            Text("\(agent.lastExitCode)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(agent.lastExitCode != 0 ? theme.orangeColor : theme.grey2Color)
                .frame(width: 74, alignment: .trailing)

            HStack(spacing: 6) {
                CCActionButton(
                    store: store,
                    id: "ag-rst-\(agent.id)",
                    title: "Restart",
                    style: .secondary,
                    size: .compact,
                    theme: theme
                ) {
                    store.restartAgent(agent)
                }

                CCActionButton(
                    store: store,
                    id: "ag-tog-\(agent.id)",
                    title: agent.pid == nil ? "Start" : "Stop",
                    style: .secondary,
                    size: .compact,
                    theme: theme
                ) {
                    store.toggleAgent(agent)
                }

                CCActionButton(
                    store: store,
                    id: "ag-log-\(agent.id)",
                    title: "Logs",
                    style: .subtleAccent,
                    size: .compact,
                    theme: theme
                ) {
                    store.viewLogs(for: shortName)
                }
            }
            .frame(width: 198, alignment: .trailing)
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 34)
        .background(isHovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
        }
    }
}
