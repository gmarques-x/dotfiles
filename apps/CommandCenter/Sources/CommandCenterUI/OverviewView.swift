import CommandCenterCore
import Darwin
import SwiftUI

public struct OverviewView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: CCDesign.sectionSpacing) {
                kpiGrid
                chartsGrid
                bottomPanelsGrid
            }
            .padding(CCDesign.pagePadding)
        }
        .background(theme.bgColor)
    }

    // MARK: - 5 Fluid Equal-Width KPI Summary Cards

    private var kpiGrid: some View {
        HStack(alignment: .top, spacing: 10) {
            cpuCard
            memoryCard
            gpuThermalCard
            networkCard
            diskCard
        }
        .frame(maxWidth: .infinity)
    }

    private var cpuCard: some View {
        let cpu = store.telemetry.cpu
        let isHovered = store.hoveredID == "kpi-cpu"
        return Button {
            store.drillDownToProcesses(sortBy: .cpu)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.accentColor)
                    CCSectionLabel("CPU", theme: theme)
                    Spacer()
                    Text(String(format: "%.1f%%", cpu.totalPercent))
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }

                // Per-core live bar strip with tracks, gradients, and hover readout
                let bars = cpu.perCorePercent.isEmpty ? Array(repeating: 0.0, count: store.hardware.totalCores) : cpu.perCorePercent
                HStack(alignment: .bottom, spacing: 2.5) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { idx, val in
                        let frac = max(0.08, min(1.0, val / 100.0))
                        let isPerf = idx < store.hardware.perfCores
                        let baseCol = val >= 65 ? theme.redColor : (isPerf ? theme.accentColor : theme.aquaColor)
                        let isHoveredCore = store.hoveredCoreIndex == idx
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
                                        .strokeBorder(isHoveredCore ? theme.fgColor.opacity(0.75) : Color.clear, lineWidth: 1)
                                )
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                        .onHover { h in
                            if h {
                                store.hoveredCoreIndex = idx
                            } else if store.hoveredCoreIndex == idx {
                                store.hoveredCoreIndex = nil
                            }
                        }
                    }
                }
                .frame(height: 30, alignment: .bottom)

                Spacer(minLength: 2)

                HStack {
                    if let cIdx = store.hoveredCoreIndex, cIdx < bars.count {
                        let isPerf = cIdx < store.hardware.perfCores
                        let label = isPerf ? "P\(cIdx + 1)" : "E\(cIdx - store.hardware.perfCores + 1)"
                        Text(String(format: "%@ · %.0f%%", label, bars[cIdx]))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isPerf ? theme.accentColor : theme.aquaColor)
                            .lineLimit(1)
                    } else {
                        Text(String(format: "Usr %.0f%% · Sys %.0f%%", cpu.userPercent, cpu.systemPercent))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(theme.grey2Color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 4)
                    Text("\(store.hardware.perfCores)P + \(store.hardware.effCores)E")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.greyColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                    .strokeBorder(isHovered ? theme.accentColor : theme.cardBorderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open Processes sorted by CPU usage")
        .onHover { h in
            if h { store.hoveredID = "kpi-cpu" } else if store.hoveredID == "kpi-cpu" { store.hoveredID = nil }
        }
    }

    private var memoryCard: some View {
        let mem = store.telemetry.memory
        let isHovered = store.hoveredID == "kpi-mem"
        let pressureColor: Color = {
            switch mem.pressureLevel {
            case .nominal: return theme.greenColor
            case .warn: return theme.yellowColor
            case .critical: return theme.redColor
            }
        }()
        return Button {
            store.drillDownToProcesses(sortBy: .memMB)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.blueColor)
                    CCSectionLabel("MEMORY", theme: theme)
                    Spacer()
                    CCStatusPill(mem.pressureLevel.rawValue, color: pressureColor)
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%.1f / %.0f GB", mem.usedGB, mem.totalGB))
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Spacer()
                    Text(String(format: "%.0f%%", mem.usedPercent))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.grey2Color)
                }

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let total = Double(max(1, mem.totalBytes))
                    HStack(spacing: 1.5) {
                        Capsule().fill(theme.blueColor).frame(width: max(2, w * (Double(mem.appBytes) / total)))
                        Capsule().fill(theme.orangeColor).frame(width: max(2, w * (Double(mem.wiredBytes) / total)))
                        Capsule().fill(theme.purpleColor).frame(width: max(2, w * (Double(mem.compressedBytes) / total)))
                        Capsule().fill(theme.aquaColor.opacity(0.75)).frame(width: max(2, w * (Double(mem.cachedBytes) / total)))
                        Spacer(minLength: 0)
                    }
                    .background(Capsule().fill(theme.bg2Color))
                }
                .frame(height: 8)

                Spacer(minLength: 2)

                HStack {
                    Text(String(format: "App %.1fG · Wired %.1fG", mem.appGB, mem.wiredGB))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(String(format: "Swap %.0f MB", mem.swapUsedMB))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.greyColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                    .strokeBorder(isHovered ? theme.accentColor : theme.cardBorderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open Processes sorted by Memory usage")
        .onHover { h in
            if h { store.hoveredID = "kpi-mem" } else if store.hoveredID == "kpi-mem" { store.hoveredID = nil }
        }
    }

    private var gpuThermalCard: some View {
        let th = store.telemetry.thermal
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.orangeColor)
                CCSectionLabel("GPU & THERMAL", theme: theme)
                Spacer()
                Text(th.gpuPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.fgColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Thermal")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(th.thermalState)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(th.thermalState == "Nominal" ? theme.greenColor : theme.orangeColor)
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
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(th.watts.map { String(format: "%.1f W", $0) } ?? "—")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.fgColor)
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
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text("AC Power")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let t = th.temperatureC {
                    Text(String(format: "%.1f °C", t))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.greyColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(
            RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }

    private var networkCard: some View {
        let net = store.telemetry.network
        let isHovered = store.hoveredID == "kpi-net"
        return Button {
            store.activeSection = .network
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "network")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.aquaColor)
                    CCSectionLabel("NETWORK", theme: theme)
                    Spacer()
                    CCStatusPill(net.displayInterfaceBadge, color: net.vpnInterface != nil ? theme.aquaColor : theme.grey2Color, monospaced: true)
                }

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(theme.aquaColor)
                                .frame(width: 5.5, height: 5.5)
                            Text("Down ↓")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.grey2Color)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Text(ByteFormatters.mbps(net.downMbps))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgColor)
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
                                .foregroundStyle(theme.grey2Color)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Text(ByteFormatters.mbps(net.upMbps))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgColor)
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
                        .foregroundStyle(theme.grey2Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text("\(store.sockets.count) sockets")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.greyColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                    .strokeBorder(isHovered ? theme.accentColor : theme.cardBorderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Open Network view")
        .onHover { h in
            if h { store.hoveredID = "kpi-net" } else if store.hoveredID == "kpi-net" { store.hoveredID = nil }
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
                    .foregroundStyle(theme.purpleColor)
                CCSectionLabel("DISK", theme: theme)
                Spacer()
                if hasTotal {
                    Text(String(format: "%.0f%%", usedPct))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.grey2Color)
                }
            }

            Text(disk.freeString)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.bg2Color)
                    Capsule()
                        .fill(theme.purpleColor)
                        .frame(width: max(2, geo.size.width * usedFrac))
                }
            }
            .frame(height: 8)

            Spacer(minLength: 2)

            HStack {
                Text(String(format: "R %.0f · W %.0f MB/s", disk.readMBps, disk.writeMBps))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Text("APFS")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.greyColor)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(
            RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }

    // MARK: - 2 Side-by-Side Telemetry Charts (Uniform 2-Row Headers)

    private var chartsGrid: some View {
        HStack(alignment: .top, spacing: CCDesign.sectionSpacing) {
            // Card 1: CPU & Memory %
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("CPU & Memory Telemetry")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.fgColor)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        CCFilterChip(
                            store: store,
                            id: "series-cpu",
                            title: "CPU %",
                            active: store.showCPUSeries,
                            tint: theme.accentColor,
                            dotColor: theme.accentColor,
                            theme: theme
                        ) {
                            store.showCPUSeries.toggle()
                        }
                        CCFilterChip(
                            store: store,
                            id: "series-mem",
                            title: "Memory %",
                            active: store.showMemSeries,
                            tint: theme.blueColor,
                            dotColor: theme.blueColor,
                            theme: theme
                        ) {
                            store.showMemSeries.toggle()
                        }
                    }
                    Text("60s rolling system utilization (%)")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.grey2Color)
                }

                CPUMemoryChartView(
                    store: store,
                    chartID: "overview-cpu-mem",
                    cpuValues: store.cpuHistory.values,
                    memValues: store.memHistory.values,
                    totalMemoryGB: store.telemetry.memory.totalGB,
                    showCPU: store.showCPUSeries,
                    showMem: store.showMemSeries,
                    theme: theme
                )
                .frame(height: 188)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))

            // Card 2: Dedicated Network Throughput (Mbps) with minimal Start/Stop Speed Test button
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Network Throughput")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.fgColor)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        CCFilterChip(
                            store: store,
                            id: "series-down",
                            title: "Down",
                            active: store.showDownSeries,
                            tint: theme.aquaColor,
                            dotColor: theme.aquaColor,
                            theme: theme
                        ) {
                            store.showDownSeries.toggle()
                        }
                        CCFilterChip(
                            store: store,
                            id: "series-up",
                            title: "Up",
                            active: store.showUpSeries,
                            tint: theme.purpleColor,
                            dotColor: theme.purpleColor,
                            theme: theme
                        ) {
                            store.showUpSeries.toggle()
                        }
                        CCActionButton(
                            store: store,
                            id: "ov-speedtest",
                            title: store.speedTest.isRunning ? "Stop" : "Speed Test",
                            style: store.speedTest.isRunning ? .destructive : .primary,
                            size: .compact,
                            dotColor: store.speedTest.isRunning ? theme.redColor : theme.onAccentColor,
                            theme: theme
                        ) {
                            store.toggleSpeedTest()
                        }
                        .help(store.speedTest.isRunning ? "Stop running speed test" : "Run networkQuality speed test (see Network tab for details)")
                    }
                    HStack(spacing: 8) {
                        Text("60s rolling upload & download (Mbps)")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.grey2Color)
                        Spacer()
                        Text(String(format: "↓ %.1f · ↑ %.1f Mbps", store.telemetry.network.downMbps, store.telemetry.network.upMbps))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.fgColor.opacity(0.85))
                    }
                }

                NetworkThroughputChartView(
                    store: store,
                    chartID: "overview-net",
                    downMbpsValues: store.netDownMbpsHistory.values,
                    upMbpsValues: store.netUpMbpsHistory.values,
                    showDown: store.showDownSeries,
                    showUp: store.showUpSeries,
                    theme: theme
                )
                .frame(height: 188)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        }
    }

    // MARK: - Equal-Height Bottom 2-Column Actionable Panels

    private var bottomPanelsGrid: some View {
        HStack(alignment: .top, spacing: CCDesign.sectionSpacing) {
            // Left: Top Resource Consumers
            VStack(spacing: 0) {
                HStack {
                    Text("Top Resource Consumers")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgColor)
                    Spacer()
                    Button("View all processes →") {
                        store.drillDownToProcesses(sortBy: .cpu)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.accentColor)
                }
                .padding(.horizontal, CCDesign.rowHorizontalPadding)
                .frame(height: 40)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.dividerColor).frame(height: 1)
                }

                if store.topCPUProcesses.isEmpty {
                    CCEmptyState(systemImage: "waveform.path.ecg", title: "No matching processes", theme: theme)
                    Spacer(minLength: 0)
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.topCPUProcesses) { proc in
                            topProcessRow(proc)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 264, alignment: .top)
            .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
            .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))

            // Right: Recent Faults & Warnings
            VStack(spacing: 0) {
                HStack {
                    Text("Recent Faults & Warnings")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgColor)
                    Spacer()
                    Button("Open Console →") {
                        store.activeSection = .logs
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.accentColor)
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
                        subtitle: "Live unified log events appear here as they occur.",
                        theme: theme
                    )
                    Spacer(minLength: 0)
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.recentIssuesLogs) { entry in
                            recentLogRow(entry)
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

    private func topProcessRow(_ proc: ProcessEntry) -> some View {
        let key = "ov-proc-\(proc.pid)"
        let hovered = store.hoveredID == key
        return HStack(spacing: 10) {
            Text(proc.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
            Text("\(proc.pid)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.greyColor)
            Spacer(minLength: 4)
            Text(String(format: "%.1f%%", proc.cpuPercent))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(proc.cpuPercent >= 40 ? theme.redColor : theme.fgColor)
                .frame(width: 54, alignment: .trailing)
            Text(ByteFormatters.memoryMB(proc.memMB))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(theme.grey2Color)
                .frame(width: 66, alignment: .trailing)

            // Reserved fixed slot prevents horizontal shift on hover
            Button("Kill") {
                store.executeSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(theme.redColor)
            .frame(width: 44, height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.redColor.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(theme.redColor.opacity(0.35), lineWidth: 1))
            .opacity((hovered && !proc.isProtected) ? 1.0 : 0.0)
            .allowsHitTesting(hovered && !proc.isProtected)
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 36)
        .background(hovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            store.inspectProcess(pid: proc.pid)
        }
        .onHover { h in
            if h { store.hoveredID = key } else if store.hoveredID == key { store.hoveredID = nil }
        }
    }

    private func recentLogRow(_ entry: LogEntry) -> some View {
        let key = "ov-log-\(entry.id)"
        let hovered = store.hoveredID == key
        let levelCol: Color = entry.level == .fault ? theme.redColor : (entry.level == .error ? theme.orangeColor : theme.yellowColor)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                CCStatusPill(entry.level.rawValue, color: levelCol, monospaced: true)
                Text(entry.processName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.fgColor)
                    .lineLimit(1)
                Spacer()
                Text(entry.timestamp)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.greyColor)
            }
            Text(entry.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.grey2Color)
                .lineLimit(1)
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .padding(.vertical, 7.5)
        .background(hovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            store.jumpToLog(entry)
        }
        .onHover { h in
            if h { store.hoveredID = key } else if store.hoveredID == key { store.hoveredID = nil }
        }
    }
}
