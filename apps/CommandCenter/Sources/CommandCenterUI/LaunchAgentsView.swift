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

        GeometryReader { geo in
            let isNarrow = geo.size.width < 680

            VStack(spacing: 0) {
                // Unified 40pt Filter Toolbar matching Processes & Live Logs
                CCToolbarBar(theme: theme) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(LaunchAgentFilter.allCases) { filter in
                                let semantic: DotfilesSemanticColor = {
                                    switch filter {
                                    case .all: return .blue
                                    case .running: return .green
                                    case .crashLoop: return .red
                                    case .stopped: return .yellow
                                    }
                                }()
                                let tint: Color = filter == .all ? theme.accentColor : theme.semanticColor(for: semantic)
                                let activeFg: Color = filter == .all ? theme.accentForegroundColor : theme.statusForegroundColor(for: semantic)
                                CCFilterChip(
                                    title: filter.rawValue,
                                    active: store.launchAgentFilter == filter,
                                    tint: tint,
                                    activeForeground: activeFg,
                                    count: store.launchAgentCount(for: filter),
                                    theme: theme
                                ) {
                                    store.launchAgentFilter = filter
                                }
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    Text("\(agents.count) of \(store.launchAgents.count) services")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .fixedSize()
                }

                CCTableHeaderRow(theme: theme) {
                    Text("Label").frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
                    if !isNarrow {
                        Text("Domain").frame(width: 68, alignment: .leading)
                    }
                    Text("Status").frame(width: isNarrow ? 98 : 104, alignment: .leading)
                    if !isNarrow {
                        Text("PID").frame(width: 58, alignment: .trailing)
                    }
                    Text("Exit").frame(width: isNarrow ? 54 : 64, alignment: .trailing)
                    Text("Controls").frame(width: isNarrow ? 190 : 198, alignment: .trailing)
                }

                if agents.isEmpty {
                    Spacer()
                    let hasSearch = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    CCEmptyState(
                        systemImage: "shield.lefthalf.filled",
                        title: "No launch agents match the current filter",
                        subtitle: "Try switching status filter or clearing the search box.",
                        theme: theme,
                        actionTitle: hasSearch ? "Clear search" : (store.launchAgentFilter != .all ? "Show all" : nil),
                        action: hasSearch
                            ? { store.searchQuery = "" }
                            : (store.launchAgentFilter != .all ? { store.launchAgentFilter = .all } : nil)
                    )
                    Spacer()
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 0) {
                            ForEach(agents) { agent in
                                let shortName = agent.label.split(separator: ".").last.map(String.init) ?? agent.label
                                LaunchAgentRowView(
                                    agent: agent,
                                    isNarrow: isNarrow,
                                    isInFlight: store.inFlightAgentLabels.contains(agent.label),
                                    theme: theme,
                                    onRestart: { store.requestAgentAction(agent, kind: .restart) },
                                    onToggle: { store.toggleAgent(agent) },
                                    onViewLogs: { store.viewLogs(for: shortName) }
                                )
                            }
                        }
                    }
                    .background(theme.bgColor)
                }
            }
            .background(theme.bgColor)
        }
    }
}

private struct LaunchAgentRowView: View {
    let agent: LaunchAgentEntry
    let isNarrow: Bool
    let isInFlight: Bool
    let theme: DotfilesThemePalette
    let onRestart: () -> Void
    let onToggle: () -> Void
    let onViewLogs: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let statusSemantic: DotfilesSemanticColor = agent.isCrashLoop ? .red : (agent.pid != nil ? .green : .yellow)
        let statusIcon: String = agent.isCrashLoop ? "exclamationmark.triangle.fill" : (agent.pid != nil ? "checkmark.circle.fill" : "pause.circle")

        HStack(spacing: 8) {
            Text(agent.label)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.fgOnBgColor)
                .lineLimit(1)
                .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)

            if !isNarrow {
                Text(agent.domain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 68, alignment: .leading)
            }

            CCStatusPill(agent.status, semantic: statusSemantic, systemImage: statusIcon, theme: theme)
                .frame(width: isNarrow ? 98 : 104, alignment: .leading)

            if !isNarrow {
                Text(agent.pid.map(String.init) ?? "—")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 58, alignment: .trailing)
            }

            Text("\(agent.lastExitCode)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(agent.lastExitCode != 0 ? theme.statusForegroundColor(for: .orange) : theme.fgMutedColor)
                .frame(width: isNarrow ? 54 : 64, alignment: .trailing)

            HStack(spacing: isNarrow ? 4 : 6) {
                CCActionButton(
                    title: "Restart",
                    style: .secondary,
                    size: .compact,
                    isDisabled: isInFlight,
                    theme: theme,
                    action: onRestart
                )
                .accessibilityLabel("Restart \(agent.label)")

                CCActionButton(
                    title: agent.pid == nil ? "Start" : "Stop",
                    style: agent.pid == nil ? .secondary : .destructive,
                    size: .compact,
                    isDisabled: isInFlight,
                    theme: theme,
                    action: onToggle
                )
                .accessibilityLabel("\(agent.pid == nil ? "Start" : "Stop") \(agent.label)")

                CCActionButton(
                    title: "Logs",
                    style: .subtleAccent,
                    size: .compact,
                    theme: theme,
                    action: onViewLogs
                )
                .accessibilityLabel("View logs for \(agent.label)")
            }
            .frame(width: isNarrow ? 190 : 198, alignment: .trailing)
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 34)
        .background(hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
        .contentShape(Rectangle())
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}
