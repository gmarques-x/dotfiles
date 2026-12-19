import CommandCenterCore
import Darwin
import SwiftUI

public struct NetworkView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: CCDesign.sectionSpacing) {
                speedTestCard
                topBandwidthCard
                listeningPortsCard
            }
            .padding(CCDesign.pagePadding)
        }
        .background(theme.bgColor)
    }

    // MARK: - Card 1: Detailed Speed Test

    private var speedTestCard: some View {
        let st = store.speedTest
        let phaseColor: Color = {
            if st.isRunning { return theme.accentColor }
            switch st.phase {
            case .complete: return theme.greenColor
            case .stopped: return theme.yellowColor
            case .failed: return theme.redColor
            default: return theme.grey2Color
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Speed Test")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(theme.fgColor)
                        CCStatusPill(st.phase.rawValue, color: phaseColor)
                        Text(st.lastRunTimestamp.map { "Last run: \($0)" } ?? "Last run: Not yet")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                    }
                    Text("Live throughput, idle vs. loaded latency, and RPM responsiveness via Apple networkQuality")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.grey2Color)
                }

                Spacer()

                CCActionButton(
                    store: store,
                    id: "net-speedtest",
                    title: st.isRunning ? "Stop Speed Test" : "Start Speed Test",
                    style: st.isRunning ? .destructive : .primary,
                    size: .regular,
                    dotColor: st.isRunning ? theme.redColor : theme.onAccentColor,
                    theme: theme
                ) {
                    store.toggleSpeedTest()
                }
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.bg2Color)
                    Capsule()
                        .fill(st.isRunning ? theme.accentColor : (st.phase == .complete ? theme.greenColor : theme.accentColor.opacity(0.45)))
                        .frame(width: max(0, geo.size.width * min(1.0, max(0.0, st.progress))))
                }
            }
            .frame(height: 6)

            // 4 Fluid Equal-Width Metric Tiles
            let downSub: String = {
                if st.isRunning {
                    return String(format: "Test peak: %.1f Mbps", st.downloadPeakMbps)
                } else if let lastDown = st.downloadMbps, st.phase == .complete {
                    return String(format: "Test: %.1f · Peak %.1f Mbps", lastDown, st.downloadPeakMbps)
                } else {
                    return String(format: "60s peak: %.1f Mbps", store.netDownMbpsHistory.peak)
                }
            }()
            let upSub: String = {
                if st.isRunning {
                    return String(format: "Test peak: %.1f Mbps", st.uploadPeakMbps)
                } else if let lastUp = st.uploadMbps, st.phase == .complete {
                    return String(format: "Test: %.1f · Peak %.1f Mbps", lastUp, st.uploadPeakMbps)
                } else {
                    return String(format: "60s peak: %.1f Mbps", store.netUpMbpsHistory.peak)
                }
            }()

            HStack(alignment: .top, spacing: 10) {
                metricBox(
                    title: "Download",
                    dot: theme.aquaColor,
                    value: ByteFormatters.mbps(store.telemetry.network.downMbps),
                    sub: downSub
                )
                metricBox(
                    title: "Upload",
                    dot: theme.purpleColor,
                    value: ByteFormatters.mbps(store.telemetry.network.upMbps),
                    sub: upSub
                )
                metricBox(
                    title: "Latency (Ping)",
                    dot: nil,
                    value: st.baseRTTMs.map { String(format: "%.1f ms", $0) } ?? "— ms",
                    sub: st.loadedRTTMs.map { String(format: "Loaded: %.1f ms", $0) } ?? "Loaded: — ms"
                )
                metricBox(
                    title: "Responsiveness",
                    dot: nil,
                    value: st.responsivenessRPM.map { "\($0) RPM" } ?? "— RPM",
                    sub: (st.downloadRPM != nil || st.uploadRPM != nil)
                        ? "DL \(st.downloadRPM.map(String.init) ?? "—") · UL \(st.uploadRPM.map(String.init) ?? "—")"
                        : "Idle / waiting"
                )
            }
            .frame(maxWidth: .infinity)

            if let err = st.errorMessage {
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.redColor)
            }

            NetworkThroughputChartView(
                store: store,
                chartID: "network-net",
                downMbpsValues: store.netDownMbpsHistory.values,
                upMbpsValues: store.netUpMbpsHistory.values,
                showDown: store.showDownSeries,
                showUp: store.showUpSeries,
                theme: theme
            )
            .frame(height: 170)

            HStack {
                let ifaceLabel = st.interfaceName ?? store.telemetry.network.displayInterfaceBadge
                let endpointLabel = st.endpointName ?? "Apple networkQuality"
                Text("Interface: \(ifaceLabel) · Server: \(endpointLabel)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.grey2Color)
                Spacer()
                Text(String(format: "Live: ↓ %.1f · ↑ %.1f Mbps", store.telemetry.network.downMbps, store.telemetry.network.upMbps))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgColor.opacity(0.85))
            }
            .padding(.top, 8)
            .overlay(alignment: .top) {
                Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
    }

    private func metricBox(title: String, dot: Color?, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.grey2Color)
                Spacer()
                if let dot {
                    Circle().fill(dot).frame(width: 6.5, height: 6.5)
                }
            }
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.fgColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.greyColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgColor))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
    }

    // MARK: - Card 2: Top Bandwidth Processes (Up & Down)

    private var topBandwidthCard: some View {
        let list = store.topBandwidthProcesses
        let aggDown = list.reduce(0.0) { $0 + $1.downMbps }
        let aggUp = list.reduce(0.0) { $0 + $1.upMbps }
        let maxDown = max(1.0, list.map(\.downMbps).max() ?? 1.0)
        let maxUp = max(0.5, list.map(\.upMbps).max() ?? 0.5)

        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Top Bandwidth Processes (Up & Down)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgColor)
                    Text(String(format: "Aggregate: ↓ %.1f · ↑ %.1f Mbps (via nettop)", aggDown, aggUp))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.grey2Color)
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(NetworkBandwidthSort.allCases) { mode in
                        CCFilterChip(
                            store: store,
                            id: "net-sort-\(mode.rawValue)",
                            title: mode.rawValue,
                            active: store.networkBandwidthSort == mode,
                            tint: mode == .down ? theme.aquaColor : (mode == .up ? theme.purpleColor : theme.accentColor),
                            theme: theme
                        ) {
                            store.networkBandwidthSort = mode
                        }
                    }
                }
            }
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.dividerColor).frame(height: 1)
            }

            if list.isEmpty {
                CCEmptyState(
                    systemImage: "arrow.up.arrow.down.circle",
                    title: "Sampling per-process bandwidth…",
                    subtitle: "Active processes appear here once nettop reports traffic deltas.",
                    theme: theme
                )
            } else {
                CCTableHeaderRow(theme: theme) {
                    Text("Process").frame(maxWidth: .infinity, alignment: .leading)
                    Text("PID").frame(width: 58, alignment: .trailing)
                    Text("Interface").frame(width: 68, alignment: .leading)
                    Text("Download ↓").frame(width: 116, alignment: .trailing)
                    Text("Upload ↑").frame(width: 116, alignment: .trailing)
                    Text("Total").frame(width: 82, alignment: .trailing)
                    Text("Actions").frame(width: 122, alignment: .trailing)
                }

                ForEach(list.prefix(20)) { proc in
                    let hoverKey = "net-bw-\(proc.pid)"
                    let isHovered = store.hoveredID == hoverKey
                    HStack(spacing: 8) {
                        Text(proc.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.fgColor)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text("\(proc.pid)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                            .frame(width: 58, alignment: .trailing)

                        Text(proc.interfaceName)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                            .frame(width: 68, alignment: .leading)

                        barCell(value: proc.downMbps, maxValue: maxDown, color: theme.aquaColor)
                            .frame(width: 116, height: 20)

                        barCell(value: proc.upMbps, maxValue: maxUp, color: theme.purpleColor)
                            .frame(width: 116, height: 20)

                        Text(ByteFormatters.mbps(proc.totalMbps))
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgColor)
                            .frame(width: 82, alignment: .trailing)

                        HStack(spacing: 6) {
                            CCActionButton(
                                store: store,
                                id: "bw-insp-\(proc.pid)",
                                title: "Inspect",
                                style: .secondary,
                                size: .compact,
                                theme: theme
                            ) {
                                store.inspectProcess(pid: proc.pid)
                            }
                            CCActionButton(
                                store: store,
                                id: "bw-kill-\(proc.pid)",
                                title: "Kill",
                                style: .destructive,
                                size: .compact,
                                isDisabled: proc.isProtected,
                                theme: theme
                            ) {
                                store.executeSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                            }
                        }
                        .frame(width: 122, alignment: .trailing)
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
        }
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
    }

    private func barCell(value: Double, maxValue: Double, color: Color) -> some View {
        let frac = min(1.0, max(0.0, value / maxValue))
        return ZStack(alignment: .trailing) {
            GeometryReader { geo in
                HStack {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color.opacity(0.22))
                        .frame(width: geo.size.width * frac)
                }
            }
            Text(ByteFormatters.mbps(value))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.fgColor)
                .padding(.horizontal, 5)
        }
    }

    // MARK: - Card 3: Listening Ports & Active Sockets

    private var listeningPortsCard: some View {
        let list = store.filteredSockets
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listening Ports & Active Sockets")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgColor)
                    Text("Local developer servers, databases, and active connections")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.grey2Color)
                }
                Spacer()
                Text("\(list.count) sockets")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(theme.grey2Color)
            }
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.dividerColor).frame(height: 1)
            }

            if list.isEmpty {
                CCEmptyState(
                    systemImage: "point.3.connected.trianglepath.dotted",
                    title: "No matching sockets found",
                    subtitle: "Try clearing the search query.",
                    theme: theme
                )
            } else {
                CCTableHeaderRow(theme: theme) {
                    Text("Endpoint").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Proto").frame(width: 56, alignment: .leading)
                    Text("State").frame(width: 104, alignment: .leading)
                    Text("Process").frame(width: 130, alignment: .leading)
                    Text("PID").frame(width: 58, alignment: .trailing)
                    Text("Actions").frame(width: 158, alignment: .trailing)
                }

                ForEach(list.prefix(60)) { sock in
                    let col: Color = sock.state == "LISTEN" ? theme.greenColor : (sock.state == "ACTIVE" ? theme.aquaColor : theme.blueColor)
                    let isProtected = sock.pid <= 1 || sock.pid == getpid()
                    let hoverKey = "sock-\(sock.id)"
                    let isHovered = store.hoveredID == hoverKey
                    HStack(spacing: 8) {
                        Text(sock.endpoint)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgColor)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(sock.proto)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                            .frame(width: 56, alignment: .leading)

                        CCStatusPill(sock.state, color: col)
                            .frame(width: 104, alignment: .leading)

                        Text(sock.processName)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.fgColor)
                            .lineLimit(1)
                            .frame(width: 130, alignment: .leading)

                        Text("\(sock.pid)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                            .frame(width: 58, alignment: .trailing)

                        HStack(spacing: 6) {
                            CCActionButton(
                                store: store,
                                id: "sock-insp-\(sock.id)",
                                title: "Inspect",
                                style: .secondary,
                                size: .compact,
                                theme: theme
                            ) {
                                store.inspectProcess(pid: sock.pid)
                            }
                            CCActionButton(
                                store: store,
                                id: "sock-kill-\(sock.id)",
                                title: "Kill Owner",
                                style: .destructive,
                                size: .compact,
                                isDisabled: isProtected,
                                theme: theme
                            ) {
                                store.executeSignal(pid: sock.pid, signal: SIGKILL, label: "SIGKILL", name: sock.processName)
                            }
                        }
                        .frame(width: 158, alignment: .trailing)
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
        }
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
    }
}
