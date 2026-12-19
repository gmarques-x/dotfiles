import CommandCenterCore
import Darwin
import SwiftUI

@MainActor
private final class CoreStripHoverModel: ObservableObject {
    @Published var hoveredCoreIndex: Int? = nil
}

public struct OverviewView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 920

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: CCDesign.sectionSpacing) {
                    kpiGrid
                    chartsGrid(isCompact: isCompact)
                    bottomPanelsGrid(isCompact: isCompact)
                }
                .padding(CCDesign.pagePadding)
            }
            .background(theme.bgColor)
        }
    }

    // MARK: - Responsive Adaptive KPI Summary Cards

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 10, alignment: .top)],
            spacing: 10
        ) {
            cpuCard
            memoryCard
            gpuThermalCard
            networkCard
            diskCard
        }
        .frame(maxWidth: .infinity)
    }

    private var cpuCard: some View {
        OverviewCPUCard(
            cpu: store.telemetry.cpu,
            hardware: store.hardware,
            theme: theme
        ) {
            store.drillDownToProcesses(sortBy: .cpu)
        }
    }

    private var memoryCard: some View {
        let mem = store.telemetry.memory
        let pressureSemantic: DotfilesSemanticColor = {
            switch mem.pressureLevel {
            case .nominal: return .green
            case .warn: return .yellow
            case .critical: return .red
            }
        }()

        return OverviewInteractiveCard(
            theme: theme,
            accessibilityLabel: String(
                format: "Memory, %.1f of %.0f gigabytes used, %.0f percent, %@ pressure",
                mem.usedGB,
                mem.totalGB,
                mem.usedPercent,
                mem.pressureLevel.rawValue
            ),
            helpText: "Open Processes sorted by Memory usage",
            action: { store.drillDownToProcesses(sortBy: .memMB) }
        ) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: .blue))
                    CCSectionLabel("MEMORY", theme: theme)
                    Spacer()
                    CCStatusPill(mem.pressureLevel.rawValue, semantic: pressureSemantic, theme: theme)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%.1f / %.0f GB", mem.usedGB, mem.totalGB))
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Spacer()
                    Text(String(format: "%.0f%%", mem.usedPercent))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }

                MemorySegmentBar(mem: mem, theme: theme)
                    .frame(height: 8)

                // Color + text legend for all 4 memory segments
                HStack(spacing: 8) {
                    memoryLegendItem("App", dot: theme.blueColor, theme: theme)
                    memoryLegendItem("Wired", dot: theme.orangeColor, theme: theme)
                    memoryLegendItem("Comp", dot: theme.purpleColor, theme: theme)
                    memoryLegendItem("Cached", dot: theme.aquaColor.opacity(0.85), theme: theme)
                }
                .lineLimit(1)

                HStack {
                    Text(String(format: "App %.1fG · Wired %.1fG", mem.appGB, mem.wiredGB))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(String(format: "Swap %.0f MB", mem.swapUsedMB))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgSubtleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }

    private func memoryLegendItem(_ label: String, dot: Color, theme: DotfilesThemePalette) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(dot)
                .frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(theme.fgMutedColor)
                .minimumScaleFactor(0.75)
        }
    }

    private var gpuThermalCard: some View {
        let th = store.telemetry.thermal
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                CCSectionLabel("GPU & THERMAL", theme: theme)
                Spacer()
                Text(th.gpuPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Thermal")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(th.thermalState)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: th.thermalState == "Nominal" ? .green : .orange))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgColor))
                .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Power")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(th.watts.map { String(format: "%.1f W", $0) } ?? "—")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgColor))
                .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            }

            Spacer(minLength: 2)

            HStack {
                if let pct = th.batteryPercent {
                    let src = th.isCharging ? "Charging" : (th.isPluggedIn ? "AC" : "Battery")
                    Text("Battery \(pct)% (\(src))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text("AC Power")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let t = th.temperatureC {
                    Text(String(format: "%.1f °C", t))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgSubtleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(
            RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var networkCard: some View {
        let net = store.telemetry.network
        return OverviewInteractiveCard(
            theme: theme,
            accessibilityLabel: String(
                format: "Network %@, download %.1f Mbps, upload %.1f Mbps, %d sockets",
                net.displayInterfaceBadge,
                net.downMbps,
                net.upMbps,
                store.sockets.count
            ),
            helpText: "Open Network view",
            action: { store.activeSection = .network }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "network")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: .aqua))
                    CCSectionLabel("NETWORK", theme: theme)
                    Spacer()
                    CCStatusPill(
                        net.displayInterfaceBadge,
                        semantic: net.vpnInterface != nil ? .aqua : .blue,
                        monospaced: true,
                        theme: theme
                    )
                }

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(theme.aquaColor)
                                .frame(width: 5.5, height: 5.5)
                            Text("Down ↓")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.fgMutedColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Text(ByteFormatters.mbps(net.downMbps))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgOnBgColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgColor))
                    .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(theme.purpleColor)
                                .frame(width: 5.5, height: 5.5)
                            Text("Up ↑")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.fgMutedColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Text(ByteFormatters.mbps(net.upMbps))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgOnBgColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgColor))
                    .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                }

                Spacer(minLength: 2)

                HStack {
                    Text(net.primaryInterface)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text("\(store.sockets.count) sockets")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgSubtleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }

    private var diskCard: some View {
        let disk = store.telemetry.disk
        let hasTotal = disk.totalBytes > 0
        let usedBytes = hasTotal && disk.totalBytes >= disk.freeBytes ? (disk.totalBytes - disk.freeBytes) : 0
        let usedFrac = hasTotal ? min(1.0, max(0.0, Double(usedBytes) / Double(disk.totalBytes))) : 0.0
        let usedPct = usedFrac * 100.0

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.statusForegroundColor(for: .purple))
                CCSectionLabel("DISK", theme: theme)
                Spacer()
                if hasTotal {
                    Text(String(format: "%.0f%%", usedPct))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }
            }

            Text(disk.freeString)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Canvas { ctx, size in
                let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height * 0.5, style: .continuous)
                ctx.fill(track, with: .color(theme.bg2Color))
                let fillWidth = max(4, size.width * CGFloat(usedFrac))
                let bar = Path(roundedRect: CGRect(x: 0, y: 0, width: fillWidth, height: size.height), cornerRadius: size.height * 0.5, style: .continuous)
                ctx.fill(bar, with: .color(theme.purpleColor))
            }
            .frame(height: 8)

            Spacer(minLength: 2)

            HStack {
                Text(String(format: "R %.0f · W %.0f MB/s", disk.readMBps, disk.writeMBps))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Text("APFS")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgSubtleColor)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(
            RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Responsive Telemetry Charts

    @ViewBuilder
    private func chartsGrid(isCompact: Bool) -> some View {
        let layout = isCompact
            ? AnyLayout(VStackLayout(spacing: CCDesign.sectionSpacing))
            : AnyLayout(HStackLayout(alignment: .top, spacing: CCDesign.sectionSpacing))

        layout {
            // Card 1: CPU & Memory %
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text("CPU & Memory Telemetry")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.fgOnBg1Color)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            cpuSeriesChips
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("CPU & Memory Telemetry")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.fgOnBg1Color)
                            cpuSeriesChips
                        }
                    }

                    Text(store.isLiveSampling ? "Rolling system utilization (%)" : "Paused · system utilization (%)")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgMutedColor)
                }

                CPUMemoryChartView(
                    cpuValues: store.cpuHistory.values,
                    memValues: store.memHistory.values,
                    timestamps: store.cpuHistory.timestamps,
                    totalMemoryGB: store.telemetry.memory.totalGB,
                    showCPU: store.showCPUSeries,
                    showMem: store.showMemSeries,
                    isPaused: !store.isLiveSampling,
                    theme: theme
                )
                .frame(height: 204)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

            // Card 2: Network Throughput (Mbps)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Text("Network Throughput")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.fgOnBg1Color)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            networkSeriesControls
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Network Throughput")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.fgOnBg1Color)
                            networkSeriesControls
                        }
                    }

                    HStack(spacing: 8) {
                        Text(store.isLiveSampling ? "Rolling upload & download (Mbps)" : "Paused · upload & download (Mbps)")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.fgMutedColor)
                        Spacer()
                        Text(String(format: "↓ %.1f · ↑ %.1f Mbps", store.telemetry.network.downMbps, store.telemetry.network.upMbps))
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(theme.fgOnBg1Color)
                    }
                }

                NetworkThroughputChartView(
                    downMbpsValues: store.netDownMbpsHistory.values,
                    upMbpsValues: store.netUpMbpsHistory.values,
                    timestamps: store.netDownMbpsHistory.timestamps,
                    showDown: store.showDownSeries,
                    showUp: store.showUpSeries,
                    isPaused: !store.isLiveSampling,
                    theme: theme
                )
                .frame(height: 204)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        }
    }

    private var cpuSeriesChips: some View {
        HStack(spacing: 6) {
            CCFilterChip(
                title: "CPU %",
                active: store.showCPUSeries,
                tint: theme.accentColor,
                activeForeground: theme.accentForegroundColor,
                dotColor: theme.accentColor,
                theme: theme
            ) {
                store.showCPUSeries.toggle()
            }
            CCFilterChip(
                title: "Memory %",
                active: store.showMemSeries,
                tint: theme.blueColor,
                activeForeground: theme.statusForegroundColor(for: .blue),
                dotColor: theme.blueColor,
                theme: theme
            ) {
                store.showMemSeries.toggle()
            }
        }
    }

    private var networkSeriesControls: some View {
        HStack(spacing: 6) {
            CCFilterChip(
                title: "Down",
                active: store.showDownSeries,
                tint: theme.aquaColor,
                activeForeground: theme.statusForegroundColor(for: .aqua),
                dotColor: theme.aquaColor,
                theme: theme
            ) {
                store.showDownSeries.toggle()
            }
            CCFilterChip(
                title: "Up",
                active: store.showUpSeries,
                tint: theme.purpleColor,
                activeForeground: theme.statusForegroundColor(for: .purple),
                dotColor: theme.purpleColor,
                theme: theme
            ) {
                store.showUpSeries.toggle()
            }
            CCActionButton(
                title: store.speedTest.isRunning ? "Stop" : "Speed Test",
                style: store.speedTest.isRunning ? .destructive : .primary,
                size: .compact,
                dotColor: store.speedTest.isRunning ? theme.statusForegroundColor(for: .red) : theme.onAccentColor,
                theme: theme
            ) {
                store.toggleSpeedTest()
            }
            .help(store.speedTest.isRunning ? "Stop running speed test" : "Run networkQuality speed test (see Network tab for details)")
        }
    }

    // MARK: - Responsive Bottom Actionable Panels

    @ViewBuilder
    private func bottomPanelsGrid(isCompact: Bool) -> some View {
        let layout = isCompact
            ? AnyLayout(VStackLayout(spacing: CCDesign.sectionSpacing))
            : AnyLayout(HStackLayout(alignment: .top, spacing: CCDesign.sectionSpacing))

        layout {
            // Top Resource Consumers
            VStack(spacing: 0) {
                HStack {
                    Text("Top Resource Consumers")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer()
                    Button("View all processes →") {
                        store.drillDownToProcesses(sortBy: .cpu)
                    }
                    .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: true))
                }
                .padding(.horizontal, CCDesign.rowHorizontalPadding)
                .frame(height: 40)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.dividerColor).frame(height: 1)
                }

                if store.topCPUProcesses.isEmpty {
                    CCEmptyState(
                        systemImage: "waveform.path.ecg",
                        title: "No matching processes",
                        subtitle: store.searchQuery.isEmpty ? nil : "Clear search to show top processes.",
                        theme: theme,
                        actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                        action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                    )
                    Spacer(minLength: 0)
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.topCPUProcesses) { proc in
                            OverviewProcessRow(
                                proc: proc,
                                theme: theme,
                                onInspect: { store.inspectProcess(pid: proc.pid) },
                                onRequestKill: {
                                    store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                                },
                                onRequestQuit: {
                                    store.requestSignal(pid: proc.pid, signal: SIGTERM, label: "SIGTERM", name: proc.name)
                                },
                                onViewLogs: { store.viewLogs(for: proc.name) }
                            )
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 264, alignment: .top)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))

            // Recent Faults & Warnings
            VStack(spacing: 0) {
                HStack {
                    Text("Recent Faults & Warnings")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer()
                    Button("Open Console →") {
                        store.activeSection = .logs
                    }
                    .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: true))
                }
                .padding(.horizontal, CCDesign.rowHorizontalPadding)
                .frame(height: 40)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.dividerColor).frame(height: 1)
                }

                if store.recentIssuesLogs.isEmpty {
                    CCEmptyState(
                        systemImage: "checkmark.shield",
                        title: "No recent faults or warnings",
                        subtitle: store.searchQuery.isEmpty ? "Live unified log events appear here as they occur." : "No log warnings match the current search.",
                        theme: theme,
                        actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                        action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                    )
                    Spacer(minLength: 0)
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.recentIssuesLogs) { entry in
                            OverviewLogRow(entry: entry, theme: theme) {
                                store.jumpToLog(entry)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 264, alignment: .top)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
        }
    }
}

// MARK: - Local-Hover Subviews

private struct OverviewInteractiveCard<Content: View>: View {
    let theme: DotfilesThemePalette
    let accessibilityLabel: String
    let helpText: String
    let action: () -> Void
    let content: Content

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        theme: DotfilesThemePalette,
        accessibilityLabel: String,
        helpText: String,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.theme = theme
        self.accessibilityLabel = accessibilityLabel
        self.helpText = helpText
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            content
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
                .overlay(
                    RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                        .strokeBorder(
                            hoverModel.isHovered ? theme.accentColor : theme.cardBorderColor,
                            lineWidth: 1
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: CCDesign.cardRadius
            )
        )
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}

private struct OverviewCPUCard: View {
    let cpu: CPUSample
    let hardware: HardwareInfo
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var coreHover = CoreStripHoverModel()

    var body: some View {
        let bars = cpu.perCorePercent.isEmpty ? Array(repeating: 0.0, count: hardware.totalCores) : cpu.perCorePercent

        OverviewInteractiveCard(
            theme: theme,
            accessibilityLabel: String(
                format: "CPU %.1f percent, User %.0f percent, System %.0f percent, %d performance and %d efficiency cores",
                cpu.totalPercent,
                cpu.userPercent,
                cpu.systemPercent,
                hardware.perfCores,
                hardware.effCores
            ),
            helpText: "Open Processes sorted by CPU usage",
            action: action
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                    CCSectionLabel("CPU", theme: theme)
                    Spacer()
                    Text(String(format: "%.1f%%", cpu.totalPercent))
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }

                HStack(alignment: .bottom, spacing: 2.5) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { idx, val in
                        let frac = max(0.08, min(1.0, val / 100.0))
                        let isPerf = idx < hardware.perfCores
                        let baseCol = val >= 65 ? theme.redColor : (isPerf ? theme.accentColor : theme.aquaColor)
                        let isHoveredCore = coreHover.hoveredCoreIndex == idx

                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(theme.bg2Color.opacity(isHoveredCore ? 0.95 : 0.55))
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [baseCol, baseCol.opacity(0.65)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: 30 * frac)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .strokeBorder(isHoveredCore ? theme.fgOnBg1Color.opacity(0.8) : Color.clear, lineWidth: 1)
                                )
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                        .onHover { h in
                            if h {
                                coreHover.hoveredCoreIndex = idx
                            } else if coreHover.hoveredCoreIndex == idx {
                                coreHover.hoveredCoreIndex = nil
                            }
                        }
                    }
                }
                .frame(height: 30, alignment: .bottom)

                Spacer(minLength: 2)

                HStack {
                    if let cIdx = coreHover.hoveredCoreIndex, cIdx < bars.count {
                        let isPerf = cIdx < hardware.perfCores
                        let label = isPerf ? "P\(cIdx + 1)" : "E\(cIdx - hardware.perfCores + 1)"
                        Text(String(format: "%@ · %.0f%%", label, bars[cIdx]))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isPerf ? theme.accentForegroundColor : theme.statusForegroundColor(for: .aqua))
                            .lineLimit(1)
                    } else {
                        Text(String(format: "Usr %.0f%% · Sys %.0f%%", cpu.userPercent, cpu.systemPercent))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(theme.fgMutedColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 4)
                    Text("\(hardware.perfCores)P + \(hardware.effCores)E")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgSubtleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }
}

private struct MemorySegmentBar: View {
    let mem: MemorySample
    let theme: DotfilesThemePalette

    var body: some View {
        Canvas { ctx, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height * 0.5, style: .continuous)
            ctx.fill(track, with: .color(theme.bg2Color))

            let total = Double(max(1, mem.totalBytes))
            let segments: [(UInt64, Color)] = [
                (mem.appBytes, theme.blueColor),
                (mem.wiredBytes, theme.orangeColor),
                (mem.compressedBytes, theme.purpleColor),
                (mem.cachedBytes, theme.aquaColor.opacity(0.85))
            ]

            var x: CGFloat = 0
            let gap: CGFloat = 1.5
            for (bytes, color) in segments {
                guard bytes > 0 else { continue }
                let rawW = size.width * CGFloat(Double(bytes) / total)
                let segW = min(size.width - x, max(2, rawW))
                guard segW > 0 else { break }
                let rect = CGRect(x: x, y: 0, width: segW, height: size.height)
                let path = Path(roundedRect: rect, cornerRadius: size.height * 0.5, style: .continuous)
                ctx.fill(path, with: .color(color))
                x += segW + gap
            }
        }
    }
}

private struct OverviewProcessRow: View {
    let proc: ProcessEntry
    let theme: DotfilesThemePalette
    let onInspect: () -> Void
    let onRequestKill: () -> Void
    let onRequestQuit: () -> Void
    let onViewLogs: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onInspect) {
                HStack(spacing: 10) {
                    Text(proc.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)
                    Text("\(proc.pid)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.fgSubtleColor)
                    Spacer(minLength: 4)
                    Text(String(format: "%.1f%%", proc.cpuPercent))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(proc.cpuPercent >= 40 ? theme.statusForegroundColor(for: .red) : theme.fgOnBg1Color)
                        .frame(width: 54, alignment: .trailing)
                    Text(ByteFormatters.memoryMB(proc.memMB))
                        .font(.system(size: 11.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(width: 66, alignment: .trailing)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(
                DotfilesPlainFocusButtonStyle(
                    theme: theme,
                    cornerRadius: 4
                )
            )
            .accessibilityLabel("Inspect \(proc.name), PID \(proc.pid), \(String(format: "%.1f%%", proc.cpuPercent)) CPU, \(ByteFormatters.memoryMB(proc.memMB))")

            Button("Kill", action: onRequestKill)
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                .disabled(proc.isProtected)
                .accessibilityLabel("Force kill \(proc.name)")
                .help(proc.isProtected ? "Protected system process" : "Confirm force kill (SIGKILL) for \(proc.name)")
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 36)
        .background(hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
        .contextMenu {
            Button("Inspect Process", action: onInspect)
            Button("View Logs", action: onViewLogs)
            if !proc.isProtected {
                Divider()
                Button("Quit (SIGTERM)", action: onRequestQuit)
                Button("Force Kill (SIGKILL)", role: .destructive, action: onRequestKill)
            }
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}

private struct OverviewLogRow: View {
    let entry: LogEntry
    let theme: DotfilesThemePalette
    let action: () -> Void

    var body: some View {
        let levelSemantic: DotfilesSemanticColor = entry.level == .fault ? .red : (entry.level == .error ? .orange : .yellow)
        let levelIcon: String = entry.level == .fault ? "xmark.octagon.fill" : (entry.level == .error ? "exclamationmark.triangle.fill" : "exclamationmark.circle")

        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    CCStatusPill(entry.level.rawValue, semantic: levelSemantic, systemImage: levelIcon, monospaced: true, theme: theme)
                    Text(entry.processName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)
                    Spacer()
                    Text(entry.timestamp)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.fgSubtleColor)
                }
                Text(entry.message)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .padding(.vertical, 7.5)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 4,
                hoverTint: theme.rowHoverColor
            )
        )
        .accessibilityLabel("\(entry.level.rawValue) from \(entry.processName) at \(entry.timestamp): \(entry.message)")
    }
}
