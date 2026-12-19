import CommandCenterCore
import Darwin
import SwiftUI

public struct ProcessesView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let list = store.filteredProcesses
        let maxMemMB = max(1024.0, store.processes.map(\.memMB).max() ?? 1024.0)

        GeometryReader { geo in
            let isNarrow = geo.size.width < 980
            let tableWidth = isNarrow || !store.inspectorVisible ? geo.size.width : (geo.size.width - 316)
            let showThreadsColumn = tableWidth >= 660
            let showUserColumn = tableWidth >= 620

            VStack(spacing: 0) {
                // Unified 40pt Category Filter Toolbar
                CCToolbarBar(theme: theme) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ProcessCategory.allCases) { cat in
                                CCFilterChip(
                                    title: cat.rawValue,
                                    active: store.processCategory == cat,
                                    tint: cat == .issues ? theme.orangeColor : theme.accentColor,
                                    activeForeground: cat == .issues ? theme.statusForegroundColor(for: .orange) : theme.accentForegroundColor,
                                    theme: theme
                                ) {
                                    store.processCategory = cat
                                }
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    Text("\(list.count) of \(store.processes.count) processes")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .fixedSize()
                }

                // Table + Right Inspector (docked when wide, overlay drawer when < 980pt)
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        processTable(
                            list: list,
                            maxMemMB: maxMemMB,
                            showUserColumn: showUserColumn,
                            showThreadsColumn: showThreadsColumn
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bgColor)

                        if store.inspectorVisible && !isNarrow {
                            inspectorPane(showCloseButton: false)
                        }
                    }

                    if store.inspectorVisible && isNarrow {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .onTapGesture {
                                DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.16)) {
                                    store.inspectorVisible = false
                                }
                            }

                        inspectorPane(showCloseButton: true)
                            .shadow(color: Color.black.opacity(0.32), radius: 16, x: -4)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    }
                }
                .animation(
                    DotfilesMotion.animation(.easeOut(duration: 0.16), reduceMotion: reduceMotion),
                    value: store.inspectorVisible
                )
            }
        }
    }

    private func processTable(
        list: [ProcessEntry],
        maxMemMB: Double,
        showUserColumn: Bool,
        showThreadsColumn: Bool
    ) -> some View {
        VStack(spacing: 0) {
            CCTableHeaderRow(theme: theme) {
                sortHeader("Name", key: .name, alignment: .leading)
                    .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
                sortHeader("PID", key: .pid, alignment: .trailing)
                    .frame(width: 50, alignment: .trailing)
                if showUserColumn {
                    sortHeader("User", key: .user, alignment: .leading)
                        .frame(minWidth: 54, maxWidth: 92, alignment: .leading)
                }
                sortHeader("CPU %", key: .cpu, alignment: .trailing)
                    .frame(width: 84, alignment: .trailing)
                sortHeader("Memory", key: .memMB, alignment: .trailing)
                    .frame(width: 90, alignment: .trailing)
                if showThreadsColumn {
                    sortHeader("Threads", key: .threads, alignment: .trailing)
                        .frame(width: 58, alignment: .trailing)
                }
                sortHeader("State", key: .state, alignment: .leading)
                    .frame(width: 86, alignment: .leading)
            }

            if list.isEmpty {
                Spacer()
                CCEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No processes match the current filter",
                    subtitle: "Try clearing the search box or switching category.",
                    theme: theme,
                    actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                    action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                )
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 0.5).id("proc-top-anchor")
                            ForEach(Array(list.enumerated()), id: \.element.id) { idx, proc in
                                ProcessRowView(
                                    proc: proc,
                                    index: idx,
                                    maxMemMB: maxMemMB,
                                    showUserColumn: showUserColumn,
                                    showThreadsColumn: showThreadsColumn,
                                    isSelected: store.selectedProcess?.pid == proc.pid,
                                    sortKey: store.processSortKey,
                                    sortAscending: store.processSortAscending,
                                    theme: theme,
                                    onSelect: { store.selectProcess(pid: proc.pid) },
                                    onRequestQuit: {
                                        store.requestSignal(pid: proc.pid, signal: SIGTERM, label: "SIGTERM", name: proc.name)
                                    },
                                    onRequestKill: {
                                        store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                                    },
                                    onToggleSuspend: {
                                        let isSuspended = proc.state == "Suspended"
                                        store.executeSignal(
                                            pid: proc.pid,
                                            signal: isSuspended ? SIGCONT : SIGSTOP,
                                            label: isSuspended ? "SIGCONT" : "SIGSTOP",
                                            name: proc.name
                                        )
                                    },
                                    onViewLogs: { store.viewLogs(for: proc.name) }
                                )
                            }
                        }
                    }
                    .onChange(of: store.processScrollTopToken) { _, _ in
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.15)) {
                            proxy.scrollTo("proc-top-anchor", anchor: .top)
                        }
                    }
                }
            }
        }
    }

    private func sortHeader(_ title: String, key: ProcessSortKey, alignment: Alignment) -> some View {
        let active = store.processSortKey == key
        let arrow = active ? (store.processSortAscending ? " ↑" : " ↓") : ""
        return Button {
            store.toggleProcessSort(key: key)
        } label: {
            Text(title + arrow)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? theme.accentForegroundColor : theme.fgMutedColor)
                .frame(maxWidth: .infinity, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
        .accessibilityLabel("Sort by \(title)")
        .accessibilityValue(active ? (store.processSortAscending ? "Ascending" : "Descending") : "Inactive")
    }

    // MARK: - Right Inspector Drawer

    private func inspectorPane(showCloseButton: Bool) -> some View {
        VStack(spacing: 0) {
            if let proc = store.selectedProcess {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(proc.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                        Text("PID \(proc.pid) · PPID \(proc.ppid) · \(proc.arch)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    Spacer(minLength: 4)
                    if showCloseButton {
                        Button {
                            DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.15)) {
                                store.inspectorVisible = false
                            }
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
                        .accessibilityLabel("Close process inspector")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.dividerColor).frame(height: 1)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        // Sparkline tile
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Live CPU")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.fgMutedColor)
                                Spacer()
                                Text("\(String(format: "%.1f%%", proc.cpuPercent)) · Mem \(ByteFormatters.memoryMB(proc.memMB))")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.fgOnBg1Color)
                            }
                            ProcessSparklineView(
                                values: store.processCPUHistory[proc.pid] ?? [proc.cpuPercent],
                                color: proc.cpuPercent >= 40 ? theme.redColor : theme.accentColor,
                                theme: theme
                            )
                            .frame(height: 76)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
                        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

                        // Action Buttons
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                CCActionButton(
                                    title: "Quit (SIGTERM)",
                                    style: .secondary,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.requestSignal(pid: proc.pid, signal: SIGTERM, label: "SIGTERM", name: proc.name)
                                }

                                CCActionButton(
                                    title: "Force Kill",
                                    style: .destructive,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                                }
                            }

                            HStack(spacing: 8) {
                                let isSuspended = proc.state == "Suspended"
                                CCActionButton(
                                    title: isSuspended ? "Resume" : "Suspend",
                                    style: .secondary,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    let sig: Int32 = isSuspended ? SIGCONT : SIGSTOP
                                    let label = isSuspended ? "SIGCONT" : "SIGSTOP"
                                    store.executeSignal(pid: proc.pid, signal: sig, label: label, name: proc.name)
                                }

                                CCActionButton(
                                    title: "View Logs →",
                                    style: .primary,
                                    size: .regular,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.viewLogs(for: proc.name)
                                }
                            }
                        }

                        // Metadata
                        VStack(alignment: .leading, spacing: 7) {
                            CCSectionLabel("METADATA", theme: theme)

                            VStack(spacing: 5) {
                                metaLine("User", proc.user)
                                metaLine("Uptime", proc.uptime)
                                metaLine("Threads", "\(proc.threads)")
                                metaLine("Bandwidth", String(format: "↓ %.1f · ↑ %.1f Mbps", proc.downMbps, proc.upMbps))
                                metaLine("State", proc.state)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
                            .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

                            if !proc.binaryPath.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Binary Path")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(theme.fgMutedColor)
                                    Text(proc.binaryPath)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgOnBg1Color)
                                        .textSelection(.enabled)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
                                .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                            }

                            if !store.selectedProcessArgs.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Arguments")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(theme.fgMutedColor)
                                    Text(store.selectedProcessArgs)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgOnBg1Color)
                                        .textSelection(.enabled)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
                                .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                            }
                        }

                        // Open Files & Sockets
                        VStack(alignment: .leading, spacing: 7) {
                            CCSectionLabel("OPEN FILES & SOCKETS", theme: theme)

                            VStack(alignment: .leading, spacing: 3) {
                                if store.selectedProcessOpenFiles.isEmpty {
                                    Text("No accessible descriptors or loading…")
                                        .font(.system(size: 11))
                                        .foregroundStyle(theme.fgSubtleColor)
                                } else {
                                    ForEach(Array(store.selectedProcessOpenFiles.prefix(16).enumerated()), id: \.offset) { _, line in
                                        Text(line)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(
                                                line.contains(":") && !line.hasPrefix("/")
                                                    ? theme.statusForegroundColor(for: .aqua)
                                                    : theme.fgMutedColor
                                            )
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
                            .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                        }
                    }
                    .padding(14)
                }
            } else {
                CCEmptyState(systemImage: "cursorarrow.click", title: "Select a process to inspect", theme: theme)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: 316)
        .background(theme.bgDimColor)
        .overlay(alignment: .leading) {
            Rectangle().fill(theme.dividerColor).frame(width: 1)
        }
    }

    private func metaLine(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(1)
        }
    }
}

private struct ProcessRowView: View {
    let proc: ProcessEntry
    let index: Int
    let maxMemMB: Double
    let showUserColumn: Bool
    let showThreadsColumn: Bool
    let isSelected: Bool
    let sortKey: ProcessSortKey
    let sortAscending: Bool
    let theme: DotfilesThemePalette
    let onSelect: () -> Void
    let onRequestQuit: () -> Void
    let onRequestKill: () -> Void
    let onToggleSuspend: () -> Void
    let onViewLogs: () -> Void

    var body: some View {
        let cpuFrac = min(1.0, max(0.0, proc.cpuPercent / 100.0))
        let cpuColor = proc.cpuPercent >= 40 ? theme.redColor : (proc.cpuPercent >= 15 ? theme.orangeColor : theme.accentColor)
        let memFrac = min(1.0, max(0.0, proc.memMB / maxMemMB))
        let memColor = memFrac >= 0.80 ? theme.orangeColor : theme.blueColor

        let badgeText: String? = {
            guard index == 0 && !sortAscending else { return nil }
            if sortKey == .cpu { return "#1 CPU" }
            if sortKey == .memMB { return "#1 RAM" }
            return nil
        }()
        let badgeSemantic: DotfilesSemanticColor = sortKey == .cpu ? .red : .blue
        let stateSemantic: DotfilesSemanticColor = proc.state == "Running" ? .green : (proc.state == "Suspended" ? .yellow : .blue)
        let stateIcon: String = proc.state == "Running" ? "play.fill" : (proc.state == "Suspended" ? "pause.fill" : "moon.fill")

        Button(action: onSelect) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text(proc.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                        .lineLimit(1)
                    if let badgeText {
                        CCStatusPill(badgeText, semantic: badgeSemantic, theme: theme)
                    }
                }
                .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)

                Text("\(proc.pid)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                    .frame(width: 50, alignment: .trailing)

                if showUserColumn {
                    Text(proc.user)
                        .font(.system(size: 11.5))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .frame(minWidth: 54, maxWidth: 92, alignment: .leading)
                }

                ZStack(alignment: .trailing) {
                    Canvas { ctx, size in
                        let w = size.width * CGFloat(cpuFrac)
                        guard w > 0 else { return }
                        let rect = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous), with: .color(cpuColor.opacity(0.22)))
                    }
                    Text(String(format: "%.1f%%", proc.cpuPercent))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            proc.cpuPercent >= 40
                                ? theme.statusForegroundColor(for: .red)
                                : (isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                        )
                        .padding(.horizontal, 5)
                }
                .frame(width: 84, height: 20)

                ZStack(alignment: .trailing) {
                    Canvas { ctx, size in
                        let w = size.width * CGFloat(memFrac)
                        guard w > 0 else { return }
                        let rect = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous), with: .color(memColor.opacity(0.20)))
                    }
                    Text(ByteFormatters.memoryMB(proc.memMB))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            memFrac >= 0.85 && sortKey == .memMB
                                ? theme.statusForegroundColor(for: .orange)
                                : (isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                        )
                        .padding(.horizontal, 5)
                }
                .frame(width: 90, height: 20)

                if showThreadsColumn {
                    Text("\(proc.threads)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .frame(width: 58, alignment: .trailing)
                }

                CCStatusPill(proc.state, semantic: stateSemantic, systemImage: stateIcon, theme: theme)
                    .frame(width: 86, alignment: .leading)
            }
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .frame(height: 30)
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
        .accessibilityLabel("\(proc.name), PID \(proc.pid), user \(proc.user), CPU \(String(format: "%.1f%%", proc.cpuPercent)), memory \(ByteFormatters.memoryMB(proc.memMB)), \(proc.state)")
        .accessibilityValue(isSelected ? "Selected" : "")
        .contextMenu {
            Button("Inspect Process", action: onSelect)
            Button("View Logs", action: onViewLogs)
            if !proc.isProtected {
                Divider()
                Button(proc.state == "Suspended" ? "Resume (SIGCONT)" : "Suspend (SIGSTOP)", action: onToggleSuspend)
                Button("Quit (SIGTERM)", action: onRequestQuit)
                Button("Force Kill (SIGKILL)", role: .destructive, action: onRequestKill)
            }
        }
    }
}
