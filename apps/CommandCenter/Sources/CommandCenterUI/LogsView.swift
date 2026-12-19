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

        GeometryReader { geo in
            let showSubsystemColumn = geo.size.width >= 600

            VStack(spacing: 0) {
                // Unified 40pt Toolbar
                CCToolbarBar(theme: theme) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        CCFilterChip(
                            title: "All",
                            active: store.selectedLogLevel == nil,
                            tint: theme.accentColor,
                            activeForeground: theme.accentForegroundColor,
                            count: store.logCount(for: nil),
                            theme: theme
                        ) {
                            store.selectedLogLevel = nil
                        }
                        ForEach(LogLevel.allCases) { lvl in
                            let semantic = semanticForLevel(lvl)
                            let chipTitle = lvl == .debug ? "Debug Level" : lvl.displayName
                            CCFilterChip(
                                title: chipTitle,
                                active: store.selectedLogLevel == lvl,
                                tint: theme.semanticColor(for: semantic),
                                activeForeground: theme.statusForegroundColor(for: semantic),
                                count: store.logCount(for: lvl),
                                theme: theme,
                                accessibilityHintText: "Filter log entries to \(lvl.displayName) level"
                            ) {
                                store.selectedLogLevel = lvl
                            }
                        }

                        if let entity = store.logEntityFilter, !entity.isEmpty {
                            HStack(spacing: 4) {
                                Text(entity)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.fgOnBg1Color)
                                Button {
                                    store.logEntityFilter = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(theme.fgOnBg1Color)
                                        .frame(
                                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
                                .accessibilityLabel("Clear entity filter \(entity)")
                                .help("Clear entity filter")
                            }
                            .padding(.leading, 9)
                            .padding(.trailing, 3)
                            .frame(height: 24)
                            .background(Capsule().fill(theme.accentColor.opacity(0.18)))
                            .overlay(Capsule().strokeBorder(theme.accentColor.opacity(0.7), lineWidth: 1))
                        }
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    if !store.isLiveSampling {
                        CCStatusPill("Paused", semantic: .yellow, systemImage: "pause.fill", theme: theme)
                    }

                    CCActionButton(
                        title: "Capture Debug",
                        style: .secondary,
                        size: .compact,
                        isActive: store.includeDebugLogs,
                        theme: theme
                    ) {
                        store.toggleDebugLogs()
                    }
                    .help("Include debug-level unified log events in stream")
                    .accessibilityLabel("Capture debug log level in stream")
                    .accessibilityValue(store.includeDebugLogs ? "Enabled" : "Disabled")

                    CCActionButton(
                        title: "Auto-scroll",
                        style: .secondary,
                        size: .compact,
                        isActive: store.logAutoScroll,
                        theme: theme
                    ) {
                        store.logAutoScroll.toggle()
                    }
                    .accessibilityLabel("Auto-scroll console to newest logs")
                    .accessibilityValue(store.logAutoScroll ? "Enabled" : "Disabled")

                    CCActionButton(
                        title: "Clear",
                        style: .secondary,
                        size: .compact,
                        theme: theme
                    ) {
                        store.clearLogs()
                    }
                    CCActionButton(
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
                Text("Time").frame(width: 82, alignment: .leading)
                Text("Level").frame(width: 76, alignment: .leading)
                Text("Process [PID]").frame(minWidth: 96, maxWidth: 148, alignment: .leading)
                if showSubsystemColumn {
                    Text("Subsystem").frame(minWidth: 80, maxWidth: 164, alignment: .leading)
                }
                Text("Message").frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            }

            // Log stream list or empty state
            if entries.isEmpty {
                Spacer()
                let hasSearch = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasFilters = store.selectedLogLevel != nil || (store.logEntityFilter?.isEmpty == false)
                CCEmptyState(
                    systemImage: "terminal",
                    title: store.logs.isEmpty ? "Log buffer is empty" : "No logs match the current filter",
                    subtitle: store.logs.isEmpty
                        ? (store.isLiveSampling ? "Streaming live macOS unified log events…" : "Live log streaming is paused (⌘P to resume).")
                        : "Try clearing search or changing the level filter.",
                    theme: theme,
                    actionTitle: hasSearch ? "Clear search" : (hasFilters ? "Reset filters" : nil),
                    action: hasSearch
                        ? { store.searchQuery = "" }
                        : (hasFilters ? { store.selectedLogLevel = nil; store.logEntityFilter = nil } : nil)
                )
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { entry in
                                LogRowView(
                                    entry: entry,
                                    semantic: semanticForLevel(entry.level),
                                    icon: iconForLevel(entry.level),
                                    showSubsystemColumn: showSubsystemColumn,
                                    isSelected: store.selectedLogID == entry.id,
                                    theme: theme,
                                    onSelect: {
                                        store.selectedLogID = (store.selectedLogID == entry.id) ? nil : entry.id
                                    },
                                    onFilterSubsystem: { store.logEntityFilter = entry.subsystem },
                                    onInspectProcess: { store.inspectProcess(pid: entry.pid) },
                                    onCopyJSON: { store.copyLogJSON(entry) }
                                )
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
    }

    private func logDetailPane(_ entry: LogEntry) -> some View {
        let semantic = semanticForLevel(entry.level)
        return VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    logDetailHeaderTitle(entry: entry, semantic: semantic)
                    Spacer()
                    logDetailHeaderActions(entry: entry)
                }
                VStack(alignment: .leading, spacing: 6) {
                    logDetailHeaderTitle(entry: entry, semantic: semantic)
                    logDetailHeaderActions(entry: entry)
                }
            }

            ScrollView(.vertical, showsIndicators: true) {
                Text(entry.message)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 82)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155, maximum: 280), spacing: 8)],
                spacing: 8
            ) {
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

    private func logDetailHeaderTitle(entry: LogEntry, semantic: DotfilesSemanticColor) -> some View {
        HStack(spacing: 8) {
            CCStatusPill(entry.level.rawValue, semantic: semantic, systemImage: iconForLevel(entry.level), monospaced: true, theme: theme)
            Text("\(entry.timestamp) · \(entry.processName) [\(entry.pid)] · \(entry.subsystem)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgMutedColor)
                .lineLimit(1)
        }
    }

    private func logDetailHeaderActions(entry: LogEntry) -> some View {
        HStack(spacing: 6) {
            CCActionButton(
                title: "Filter subsystem",
                style: .secondary,
                size: .compact,
                theme: theme
            ) {
                store.logEntityFilter = entry.subsystem
            }
            CCActionButton(
                title: "Inspect process",
                style: .secondary,
                size: .compact,
                theme: theme
            ) {
                store.inspectProcess(pid: entry.pid)
            }
            CCActionButton(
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
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
            .accessibilityLabel("Close log detail")
            .help("Close log detail")
        }
    }

    private func detailPill(_ key: String, _ val: String) -> some View {
        HStack(spacing: 4) {
            Text("\(key):")
                .foregroundStyle(theme.fgMutedColor)
            Text(val)
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(1)
        }
        .font(.system(size: 10.5, design: .monospaced))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
    }

    private func semanticForLevel(_ level: LogLevel) -> DotfilesSemanticColor {
        switch level {
        case .fault: return .red
        case .error: return .orange
        case .warn: return .yellow
        case .info: return .blue
        case .debug: return .purple
        case .default: return .aqua
        }
    }

    private func iconForLevel(_ level: LogLevel) -> String {
        switch level {
        case .fault: return "xmark.octagon.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .warn: return "exclamationmark.circle"
        case .info: return "info.circle"
        case .debug: return "ladybug"
        case .default: return "text.alignleft"
        }
    }
}

private struct LogRowView: View {
    let entry: LogEntry
    let semantic: DotfilesSemanticColor
    let icon: String
    let showSubsystemColumn: Bool
    let isSelected: Bool
    let theme: DotfilesThemePalette
    let onSelect: () -> Void
    let onFilterSubsystem: () -> Void
    let onInspectProcess: () -> Void
    let onCopyJSON: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Text(entry.timestamp)
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgSubtleColor)
                    .frame(width: 82, alignment: .leading)

                CCStatusPill(entry.level.rawValue, semantic: semantic, systemImage: icon, monospaced: true, theme: theme)
                    .frame(width: 76, alignment: .leading)

                Text("\(entry.processName) [\(entry.pid)]")
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                    .lineLimit(1)
                    .frame(minWidth: 96, maxWidth: 148, alignment: .leading)

                if showSubsystemColumn {
                    Text(entry.subsystem)
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .frame(minWidth: 80, maxWidth: 164, alignment: .leading)
                }

                Text(entry.message)
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                    .lineLimit(1)
                    .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11, design: .monospaced))
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .frame(height: 26)
            .background(isSelected ? theme.selectionBgColor.opacity(0.65) : Color.clear)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 4,
                hoverTint: isSelected ? nil : theme.rowHoverColor
            )
        )
        .accessibilityLabel("\(entry.level.rawValue) at \(entry.timestamp), \(entry.processName) PID \(entry.pid): \(entry.message)")
        .accessibilityValue(isSelected ? "Selected" : "")
        .contextMenu {
            Button("Inspect Process", action: onInspectProcess)
            Button("Filter Subsystem", action: onFilterSubsystem)
            Button("Copy JSON", action: onCopyJSON)
        }
    }
}
