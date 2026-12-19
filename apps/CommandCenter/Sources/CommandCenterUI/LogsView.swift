import CommandCenterCore
import SwiftUI

public struct LogsView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let entries = store.filteredLogs

        VStack(spacing: 0) {
            // Unified 40pt Toolbar
            CCToolbarBar(theme: theme) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        CCFilterChip(
                            store: store,
                            id: "log-lvl-all",
                            title: "All",
                            active: store.selectedLogLevel == nil,
                            tint: theme.accentColor,
                            count: store.logCount(for: nil),
                            theme: theme
                        ) {
                            store.selectedLogLevel = nil
                        }
                        ForEach(LogLevel.allCases) { lvl in
                            let col = colorForLevel(lvl)
                            CCFilterChip(
                                store: store,
                                id: "log-lvl-\(lvl.rawValue)",
                                title: lvl.displayName,
                                active: store.selectedLogLevel == lvl,
                                tint: col,
                                count: store.logCount(for: lvl),
                                theme: theme
                            ) {
                                store.selectedLogLevel = lvl
                            }
                        }

                        if let entity = store.logEntityFilter, !entity.isEmpty {
                            HStack(spacing: 5) {
                                Text(entity)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.fgColor)
                                Button {
                                    store.logEntityFilter = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(theme.fgColor.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Capsule().fill(theme.accentColor.opacity(0.18)))
                            .overlay(Capsule().strokeBorder(theme.accentColor.opacity(0.7), lineWidth: 1))
                        }
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    CCActionButton(
                        store: store,
                        id: "log-debug",
                        title: "Debug",
                        style: .secondary,
                        size: .compact,
                        isActive: store.includeDebugLogs,
                        theme: theme
                    ) {
                        store.toggleDebugLogs()
                    }
                    CCActionButton(
                        store: store,
                        id: "log-autoscroll",
                        title: "Auto-scroll",
                        style: .secondary,
                        size: .compact,
                        isActive: store.logAutoScroll,
                        theme: theme
                    ) {
                        store.logAutoScroll.toggle()
                    }
                    CCActionButton(
                        store: store,
                        id: "log-clear",
                        title: "Clear",
                        style: .secondary,
                        size: .compact,
                        theme: theme
                    ) {
                        store.clearLogs()
                    }
                    CCActionButton(
                        store: store,
                        id: "log-export",
                        title: "Export",
                        style: .secondary,
                        size: .compact,
                        theme: theme
                    ) {
                        store.exportLogsToClipboard()
                    }
                }
            }

            // Unified 28pt sans-serif Table Header
            CCTableHeaderRow(theme: theme) {
                Text("Time").frame(width: 92, alignment: .leading)
                Text("Level").frame(width: 72, alignment: .leading)
                Text("Process [PID]").frame(width: 158, alignment: .leading)
                Text("Subsystem").frame(width: 176, alignment: .leading)
                Text("Message").frame(maxWidth: .infinity, alignment: .leading)
            }

            // Log stream list or empty state
            if entries.isEmpty {
                Spacer()
                CCEmptyState(
                    systemImage: "terminal",
                    title: store.logs.isEmpty ? "Log buffer is empty" : "No logs match the current filter",
                    subtitle: store.logs.isEmpty ? "Streaming live macOS unified log events…" : "Try clearing search or changing the level filter.",
                    theme: theme
                )
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { entry in
                                logRow(entry)
                            }
                            Color.clear.frame(height: 1).id("logs-bottom-anchor")
                        }
                    }
                    .background(theme.bgColor)
                    .onChange(of: entries.last?.id) { _, _ in
                        if store.logAutoScroll {
                            proxy.scrollTo("logs-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
            }

            // Bottom detail inspector
            if let entry = store.selectedLog {
                logDetailPane(entry)
            }
        }
        .background(theme.bgColor)
    }

    private func logRow(_ entry: LogEntry) -> some View {
        let col = colorForLevel(entry.level)
        let isSelected = store.selectedLogID == entry.id
        let hoverKey = "log-\(entry.id)"
        let isHovered = store.hoveredID == hoverKey
        return HStack(spacing: 8) {
            Text(entry.timestamp)
                .foregroundStyle(theme.greyColor)
                .frame(width: 92, alignment: .leading)

            CCStatusPill(entry.level.rawValue, color: col, monospaced: true)
                .frame(width: 72, alignment: .leading)

            Text("\(entry.processName) [\(entry.pid)]")
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
                .frame(width: 158, alignment: .leading)

            Text(entry.subsystem)
                .foregroundStyle(theme.grey2Color)
                .lineLimit(1)
                .frame(width: 176, alignment: .leading)

            Text(entry.message)
                .foregroundStyle(theme.fgColor.opacity(0.92))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 26)
        .background(
            isSelected
                ? theme.selectionBgColor.opacity(0.65)
                : (isHovered ? theme.rowHoverColor : Color.clear)
        )
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectedLogID = (store.selectedLogID == entry.id) ? nil : entry.id
        }
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
        }
    }

    private func logDetailPane(_ entry: LogEntry) -> some View {
        let col = colorForLevel(entry.level)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                CCStatusPill(entry.level.rawValue, color: col, monospaced: true)

                Text("\(entry.timestamp) · \(entry.processName) [\(entry.pid)] · \(entry.subsystem)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.grey2Color)
                    .lineLimit(1)

                Spacer()

                CCActionButton(
                    store: store,
                    id: "log-det-sub",
                    title: "Filter subsystem",
                    style: .secondary,
                    size: .compact,
                    theme: theme
                ) {
                    store.logEntityFilter = entry.subsystem
                }
                CCActionButton(
                    store: store,
                    id: "log-det-insp",
                    title: "Inspect process",
                    style: .secondary,
                    size: .compact,
                    theme: theme
                ) {
                    store.inspectProcess(pid: entry.pid)
                }
                CCActionButton(
                    store: store,
                    id: "log-det-copy",
                    title: "Copy JSON",
                    style: .subtleAccent,
                    size: .compact,
                    theme: theme
                ) {
                    store.copyLogJSON(entry)
                }
                Button {
                    store.selectedLogID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.grey2Color)
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: CCDesign.controlRadius).fill(store.hoveredID == "log-det-close" ? theme.bg2Color : Color.clear))
                }
                .buttonStyle(.plain)
                .onHover { h in
                    if h { store.hoveredID = "log-det-close" } else if store.hoveredID == "log-det-close" { store.hoveredID = nil }
                }
            }

            ScrollView(.vertical, showsIndicators: true) {
                Text(entry.message)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgColor)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 82)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

            HStack(spacing: 8) {
                detailPill("Subsystem", entry.subsystem)
                detailPill("Category", entry.category)
                detailPill("Thread ID", entry.threadID)
                detailPill("Activity ID", entry.activityID)
            }
        }
        .padding(12)
        .background(theme.bgDimColor)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.dividerColor).frame(height: 1)
        }
    }

    private func detailPill(_ key: String, _ val: String) -> some View {
        HStack(spacing: 4) {
            Text("\(key):")
                .foregroundStyle(theme.grey2Color)
            Text(val)
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
        }
        .font(.system(size: 10.5, design: .monospaced))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
    }

    private func colorForLevel(_ level: LogLevel) -> Color {
        switch level {
        case .fault: return theme.redColor
        case .error: return theme.orangeColor
        case .warn: return theme.yellowColor
        case .info: return theme.blueColor
        case .debug: return theme.purpleColor
        case .default: return theme.grey2Color
        }
    }
}
