import CommandCenterCore
import Darwin
import SwiftUI

public struct ProcessesView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let list = store.filteredProcesses
        let maxMemMB = max(1024.0, store.processes.map(\.memMB).max() ?? 1024.0)

        VStack(spacing: 0) {
            // Unified 40pt Category Filter Toolbar
            CCToolbarBar(theme: theme) {
                HStack(spacing: 6) {
                    ForEach(ProcessCategory.allCases) { cat in
                        CCFilterChip(
                            store: store,
                            id: "proc-cat-\(cat.rawValue)",
                            title: cat.rawValue,
                            active: store.processCategory == cat,
                            tint: cat == .issues ? theme.orangeColor : theme.accentColor,
                            theme: theme
                        ) {
                            store.processCategory = cat
                        }
                    }
                }

                Spacer()

                Text("\(list.count) of \(store.processes.count) processes")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)
            }

            // Table + Right Inspector
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    CCTableHeaderRow(theme: theme) {
                        sortHeader("Name", key: .name, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        sortHeader("PID", key: .pid, alignment: .trailing)
                            .frame(width: 62, alignment: .trailing)
                        sortHeader("User", key: .user, alignment: .leading)
                            .frame(width: 96, alignment: .leading)
                        sortHeader("CPU %", key: .cpu, alignment: .trailing)
                            .frame(width: 108, alignment: .trailing)
                        sortHeader("Memory", key: .memMB, alignment: .trailing)
                            .frame(width: 118, alignment: .trailing)
                        sortHeader("Threads", key: .threads, alignment: .trailing)
                            .frame(width: 62, alignment: .trailing)
                        sortHeader("State", key: .state, alignment: .leading)
                            .frame(width: 88, alignment: .leading)
                    }

                    if list.isEmpty {
                        Spacer()
                        CCEmptyState(
                            systemImage: "magnifyingglass",
                            title: "No processes match the current filter",
                            subtitle: "Try clearing the search box or switching category.",
                            theme: theme
                        )
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView(.vertical, showsIndicators: true) {
                                LazyVStack(spacing: 0) {
                                    Color.clear.frame(height: 0.5).id("proc-top-anchor")
                                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, proc in
                                        processRow(proc, index: idx, maxMemMB: maxMemMB)
                                    }
                                }
                            }
                            .onChange(of: store.processScrollTopToken) { _, _ in
                                withAnimation(.easeOut(duration: 0.15)) {
                                    proxy.scrollTo("proc-top-anchor", anchor: .top)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)

                if store.inspectorVisible {
                    inspectorPane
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
                .foregroundStyle(active ? theme.accentColor : theme.grey2Color)
                .frame(maxWidth: .infinity, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func processRow(_ proc: ProcessEntry, index: Int, maxMemMB: Double) -> some View {
        let isSelected = store.selectedProcess?.pid == proc.pid
        let hoverKey = "proc-\(proc.pid)"
        let isHovered = store.hoveredID == hoverKey
        let cpuFrac = min(1.0, max(0.0, proc.cpuPercent / 100.0))
        let cpuColor = proc.cpuPercent >= 40 ? theme.redColor : (proc.cpuPercent >= 15 ? theme.orangeColor : theme.accentColor)
        let memFrac = min(1.0, max(0.0, proc.memMB / maxMemMB))
        let memColor = memFrac >= 0.80 ? theme.orangeColor : theme.blueColor

        let badgeText: String? = {
            guard index == 0 && !store.processSortAscending else { return nil }
            if store.processSortKey == .cpu { return "#1 CPU" }
            if store.processSortKey == .memMB { return "#1 RAM" }
            return nil
        }()
        let badgeColor = store.processSortKey == .cpu ? theme.redColor : theme.blueColor
        let stateColor: Color = proc.state == "Running" ? theme.greenColor : (proc.state == "Suspended" ? theme.yellowColor : theme.grey2Color)

        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(proc.name)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(theme.fgColor)
                    .lineLimit(1)
                if let badgeText {
                    CCStatusPill(badgeText, color: badgeColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("\(proc.pid)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.grey2Color)
                .frame(width: 62, alignment: .trailing)

            Text(proc.user)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.grey2Color)
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)

            ZStack(alignment: .trailing) {
                GeometryReader { geo in
                    HStack {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(cpuColor.opacity(0.22))
                            .frame(width: geo.size.width * cpuFrac)
                    }
                }
                Text(String(format: "%.1f%%", proc.cpuPercent))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(proc.cpuPercent >= 40 ? theme.redColor : theme.fgColor)
                    .padding(.horizontal, 5)
            }
            .frame(width: 108, height: 20)

            ZStack(alignment: .trailing) {
                GeometryReader { geo in
                    HStack {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(memColor.opacity(0.20))
                            .frame(width: geo.size.width * memFrac)
                    }
                }
                Text(ByteFormatters.memoryMB(proc.memMB))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(memFrac >= 0.85 && store.processSortKey == .memMB ? theme.orangeColor : theme.fgColor)
                    .padding(.horizontal, 5)
            }
            .frame(width: 118, height: 20)

            Text("\(proc.threads)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.grey2Color)
                .frame(width: 62, alignment: .trailing)

            CCStatusPill(proc.state, color: stateColor)
                .frame(width: 88, alignment: .leading)
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 30)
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
            store.selectProcess(pid: proc.pid)
        }
        .onHover { h in
            if h { store.hoveredID = hoverKey } else if store.hoveredID == hoverKey { store.hoveredID = nil }
        }
    }

    // MARK: - Right Inspector Drawer

    private var inspectorPane: some View {
        VStack(spacing: 0) {
            if let proc = store.selectedProcess {
                VStack(alignment: .leading, spacing: 2) {
                    Text(proc.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.fgColor)
                        .lineLimit(1)
                    Text("PID \(proc.pid) · PPID \(proc.ppid) · \(proc.arch)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.grey2Color)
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
                                Text("Live CPU & Memory")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.grey2Color)
                                Spacer()
                                Text("\(String(format: "%.1f%%", proc.cpuPercent)) · \(ByteFormatters.memoryMB(proc.memMB))")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(theme.fgColor)
                            }
                            ProcessSparklineView(
                                store: store,
                                chartID: "inspector-sparkline",
                                values: store.processCPUHistory[proc.pid] ?? [proc.cpuPercent, proc.cpuPercent],
                                color: proc.cpuPercent >= 40 ? theme.redColor : theme.accentColor,
                                theme: theme
                            )
                            .frame(height: 68)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bg1Color))
                        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

                        // Action Buttons (unified CCActionButton)
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                CCActionButton(
                                    store: store,
                                    id: "insp-term-\(proc.pid)",
                                    title: "Quit (SIGTERM)",
                                    style: .secondary,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.requestSignal(pid: proc.pid, signal: SIGTERM, label: "SIGTERM")
                                }

                                CCActionButton(
                                    store: store,
                                    id: "insp-kill-\(proc.pid)",
                                    title: "Force Kill",
                                    style: .destructive,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL")
                                }
                            }

                            HStack(spacing: 8) {
                                let isSuspended = proc.state == "Suspended"
                                CCActionButton(
                                    store: store,
                                    id: "insp-susp-\(proc.pid)",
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
                                    store: store,
                                    id: "insp-logs-\(proc.pid)",
                                    title: "View Logs →",
                                    style: .primary,
                                    size: .regular,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.viewLogs(for: proc.name)
                                }
                            }

                            if store.pendingKillPID == proc.pid {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Send \(store.pendingKillSignalLabel) to \(proc.name) (PID \(proc.pid))?")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(theme.fgColor)
                                    HStack(spacing: 8) {
                                        Spacer()
                                        CCActionButton(
                                            store: store,
                                            id: "insp-cancel-kill",
                                            title: "Cancel",
                                            style: .secondary,
                                            size: .compact,
                                            theme: theme
                                        ) {
                                            store.cancelPendingKill()
                                        }

                                        CCActionButton(
                                            store: store,
                                            id: "insp-confirm-kill",
                                            title: "Confirm Kill",
                                            style: .destructive,
                                            size: .compact,
                                            theme: theme
                                        ) {
                                            store.confirmPendingKill()
                                        }
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.redColor.opacity(0.11)))
                                .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.redColor.opacity(0.65), lineWidth: 1))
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
                                        .foregroundStyle(theme.grey2Color)
                                    Text(proc.binaryPath)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgColor)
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
                                        .foregroundStyle(theme.grey2Color)
                                    Text(store.selectedProcessArgs)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgColor)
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
                                        .foregroundStyle(theme.greyColor)
                                } else {
                                    ForEach(Array(store.selectedProcessOpenFiles.prefix(16).enumerated()), id: \.offset) { _, line in
                                        Text(line)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(line.contains(":") && !line.hasPrefix("/") ? theme.aquaColor : theme.grey2Color)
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
                .foregroundStyle(theme.grey2Color)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
        }
    }
}
