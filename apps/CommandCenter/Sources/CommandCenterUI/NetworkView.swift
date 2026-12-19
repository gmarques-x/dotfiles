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
        GeometryReader { geo in
            let cardWidth = max(320, geo.size.width - CCDesign.pagePadding * 2)
            let isCompactTable = cardWidth < 660

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: CCDesign.sectionSpacing) {
                    speedTestCard
                    topBandwidthCard(isCompact: isCompactTable)
                    listeningPortsCard(isCompact: isCompactTable)
                }
                .padding(CCDesign.pagePadding)
            }
            .background(theme.bgColor)
        }
    }

    // MARK: - Card 1: Detailed Speed Test

    private var speedTestCard: some View {
        let st = store.speedTest
        let phaseSemantic: DotfilesSemanticColor = {
            if st.isRunning { return .blue }
            switch st.phase {
            case .complete: return .green
            case .stopped: return .yellow
            case .failed: return .red
            default: return .blue
            }
        }()
        let phaseIcon: String = {
            if st.isRunning { return "speedometer" }
            switch st.phase {
            case .complete: return "checkmark.circle.fill"
            case .stopped: return "pause.circle.fill"
            case .failed: return "exclamationmark.triangle.fill"
            default: return "circle"
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    speedTestHeaderTitle(st: st, phaseSemantic: phaseSemantic, phaseIcon: phaseIcon)
                    Spacer()
                    speedTestActionButton(st: st)
                }
                VStack(alignment: .leading, spacing: 8) {
                    speedTestHeaderTitle(st: st, phaseSemantic: phaseSemantic, phaseIcon: phaseIcon)
                    speedTestActionButton(st: st)
                }
            }

            // Progress bar (Canvas avoids nested GeometryReader overhead)
            Canvas { ctx, size in
                let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height * 0.5, style: .continuous)
                ctx.fill(track, with: .color(theme.bg2Color))
                let frac = CGFloat(min(1.0, max(0.0, st.progress)))
                let fillW = size.width * frac
                if fillW > 0 {
                    let fillColor = st.isRunning ? theme.accentColor : (st.phase == .complete ? theme.greenColor : theme.accentColor.opacity(0.45))
                    let bar = Path(roundedRect: CGRect(x: 0, y: 0, width: fillW, height: size.height), cornerRadius: size.height * 0.5, style: .continuous)
                    ctx.fill(bar, with: .color(fillColor))
                }
            }
            .frame(height: 6)

            // 4 Responsive Metric Tiles
            let downSub: String = {
                if st.isRunning {
                    return String(format: "Test peak: %.1f Mbps", st.downloadPeakMbps)
                } else if let lastDown = st.downloadMbps, st.phase == .complete {
                    return String(format: "Test: %.1f · Peak %.1f Mbps", lastDown, st.downloadPeakMbps)
                } else {
                    return String(format: "Rolling peak: %.1f Mbps", store.netDownMbpsHistory.peak)
                }
            }()
            let upSub: String = {
                if st.isRunning {
                    return String(format: "Test peak: %.1f Mbps", st.uploadPeakMbps)
                } else if let lastUp = st.uploadMbps, st.phase == .complete {
                    return String(format: "Test: %.1f · Peak %.1f Mbps", lastUp, st.uploadPeakMbps)
                } else {
                    return String(format: "Rolling peak: %.1f Mbps", store.netUpMbpsHistory.peak)
                }
            }()

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155, maximum: 280), spacing: 10, alignment: .top)],
                spacing: 10
            ) {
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
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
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
            .frame(height: 188)

            HStack {
                let ifaceLabel = st.interfaceName ?? store.telemetry.network.displayInterfaceBadge
                let endpointLabel = st.endpointName ?? "Apple networkQuality"
                Text("Interface: \(ifaceLabel) · Server: \(endpointLabel)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "Live: ↓ %.1f · ↑ %.1f Mbps", store.telemetry.network.downMbps, store.telemetry.network.upMbps))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.fgOnBg1Color)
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

    private func speedTestHeaderTitle(
        st: SpeedTestSnapshot,
        phaseSemantic: DotfilesSemanticColor,
        phaseIcon: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text("Speed Test")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                CCStatusPill(st.phase.rawValue, semantic: phaseSemantic, systemImage: phaseIcon, theme: theme)
                Text(st.lastRunTimestamp.map { "Last run: \($0)" } ?? "Last run: Not yet")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
            }
            Text("Live throughput, idle vs. loaded latency, and RPM responsiveness via Apple networkQuality")
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
        }
    }

    private func speedTestActionButton(st: SpeedTestSnapshot) -> some View {
        CCActionButton(
            title: st.isRunning ? "Stop Speed Test" : "Start Speed Test",
            style: st.isRunning ? .destructive : .primary,
            size: .regular,
            dotColor: st.isRunning ? theme.statusForegroundColor(for: .red) : theme.onAccentColor,
            theme: theme
        ) {
            store.toggleSpeedTest()
        }
    }

    private func metricBox(title: String, dot: Color?, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                Spacer()
                if let dot {
                    Circle().fill(dot).frame(width: 6.5, height: 6.5)
                }
            }
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgOnBgColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgSubtleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgColor))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Card 2: Top Bandwidth Processes (Up & Down)

    private func topBandwidthCard(isCompact: Bool) -> some View {
        let list = store.topBandwidthProcesses
        let aggDown = list.reduce(0.0) { $0 + $1.downMbps }
        let aggUp = list.reduce(0.0) { $0 + $1.upMbps }
        let maxDown = max(1.0, list.map(\.downMbps).max() ?? 1.0)
        let maxUp = max(0.5, list.map(\.upMbps).max() ?? 0.5)

        return VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    bandwidthCardHeaderTitle(aggDown: aggDown, aggUp: aggUp)
                    Spacer()
                    bandwidthSortChips
                }
                VStack(alignment: .leading, spacing: 8) {
                    bandwidthCardHeaderTitle(aggDown: aggDown, aggUp: aggUp)
                    bandwidthSortChips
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
                    title: store.searchQuery.isEmpty ? "Sampling per-process bandwidth…" : "No matching bandwidth processes",
                    subtitle: store.searchQuery.isEmpty ? "Active processes appear here once nettop reports traffic deltas." : "Clear search to view all active processes.",
                    theme: theme,
                    actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                    action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                )
            } else {
                CCTableHeaderRow(theme: theme) {
                    Text("Process").frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                    if !isCompact {
                        Text("PID").frame(width: 52, alignment: .trailing)
                        Text("Interface").frame(width: 60, alignment: .leading)
                    }
                    Text("Download ↓").frame(width: isCompact ? 76 : 100, alignment: .trailing)
                    Text("Upload ↑").frame(width: isCompact ? 76 : 100, alignment: .trailing)
                    Text("Total").frame(width: isCompact ? 68 : 76, alignment: .trailing)
                    Text("Actions").frame(width: isCompact ? 116 : 122, alignment: .trailing)
                }

                LazyVStack(spacing: 0) {
                    ForEach(list.prefix(20)) { proc in
                        BandwidthRowView(
                            proc: proc,
                            maxDown: maxDown,
                            maxUp: maxUp,
                            isCompact: isCompact,
                            theme: theme,
                            onInspect: { store.inspectProcess(pid: proc.pid) },
                            onRequestKill: {
                                store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                            }
                        )
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
    }

    private func bandwidthCardHeaderTitle(aggDown: Double, aggUp: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Top Bandwidth Processes (Up & Down)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.fgOnBg1Color)
            Text(String(format: "Aggregate: ↓ %.1f · ↑ %.1f Mbps (via nettop)", aggDown, aggUp))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgMutedColor)
        }
    }

    private var bandwidthSortChips: some View {
        HStack(spacing: 6) {
            ForEach(NetworkBandwidthSort.allCases) { mode in
                let semantic: DotfilesSemanticColor = mode == .down ? .aqua : (mode == .up ? .purple : .green)
                CCFilterChip(
                    title: mode.rawValue,
                    active: store.networkBandwidthSort == mode,
                    tint: mode == .down ? theme.aquaColor : (mode == .up ? theme.purpleColor : theme.accentColor),
                    activeForeground: mode == .total ? theme.accentForegroundColor : theme.statusForegroundColor(for: semantic),
                    theme: theme
                ) {
                    store.networkBandwidthSort = mode
                }
            }
        }
    }

    // MARK: - Card 3: Listening Ports & Active Sockets

    private func listeningPortsCard(isCompact: Bool) -> some View {
        let list = store.filteredSockets
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listening Ports & Active Sockets")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Text("Local developer servers, databases, and active connections")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
                Text("\(list.count) sockets")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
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
                    subtitle: store.searchQuery.isEmpty ? "Listening TCP/UDP sockets appear here." : "Try clearing the search query.",
                    theme: theme,
                    actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                    action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                )
            } else {
                CCTableHeaderRow(theme: theme) {
                    Text("Endpoint").frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
                    if !isCompact {
                        Text("Proto").frame(width: 48, alignment: .leading)
                    }
                    Text("State").frame(width: isCompact ? 94 : 102, alignment: .leading)
                    Text("Process").frame(minWidth: 80, maxWidth: isCompact ? 110 : 130, alignment: .leading)
                    if !isCompact {
                        Text("PID").frame(width: 52, alignment: .trailing)
                    }
                    Text("Actions").frame(width: isCompact ? 150 : 158, alignment: .trailing)
                }

                LazyVStack(spacing: 0) {
                    ForEach(list.prefix(60)) { sock in
                        let isProtected = store.isProtectedProcess(pid: sock.pid, fallbackName: sock.processName)
                        SocketRowView(
                            sock: sock,
                            isProtected: isProtected,
                            isCompact: isCompact,
                            theme: theme,
                            onInspect: { store.inspectProcess(pid: sock.pid) },
                            onRequestKill: {
                                store.requestSignal(pid: sock.pid, signal: SIGKILL, label: "SIGKILL", name: sock.processName)
                            }
                        )
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: CCDesign.cardRadius, style: .continuous))
    }
}

// MARK: - Local-Hover Row Views

private struct BandwidthRowView: View {
    let proc: ProcessEntry
    let maxDown: Double
    let maxUp: Double
    let isCompact: Bool
    let theme: DotfilesThemePalette
    let onInspect: () -> Void
    let onRequestKill: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(proc.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(1)
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)

            if !isCompact {
                Text("\(proc.pid)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 52, alignment: .trailing)

                Text(proc.interfaceName)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 60, alignment: .leading)
            }

            bandwidthBarCell(value: proc.downMbps, maxValue: maxDown, color: theme.aquaColor)
                .frame(width: isCompact ? 76 : 100, height: 20)

            bandwidthBarCell(value: proc.upMbps, maxValue: maxUp, color: theme.purpleColor)
                .frame(width: isCompact ? 76 : 100, height: 20)

            Text(ByteFormatters.mbps(proc.totalMbps))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgOnBg1Color)
                .frame(width: isCompact ? 68 : 76, alignment: .trailing)

            HStack(spacing: isCompact ? 4 : 6) {
                CCActionButton(
                    title: "Inspect",
                    style: .secondary,
                    size: .compact,
                    theme: theme,
                    action: onInspect
                )
                CCActionButton(
                    title: "Kill",
                    style: .destructive,
                    size: .compact,
                    isDisabled: proc.isProtected,
                    theme: theme,
                    action: onRequestKill
                )
                .help(proc.isProtected ? "Protected system process" : "Confirm force kill (SIGKILL) for \(proc.name)")
            }
            .frame(width: isCompact ? 116 : 122, alignment: .trailing)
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

    private func bandwidthBarCell(value: Double, maxValue: Double, color: Color) -> some View {
        let frac = min(1.0, max(0.0, maxValue > 0 ? value / maxValue : 0))
        return ZStack(alignment: .trailing) {
            Canvas { ctx, size in
                let w = size.width * CGFloat(frac)
                guard w > 0 else { return }
                let rect = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous), with: .color(color.opacity(0.22)))
            }
            Text(ByteFormatters.mbps(value))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgOnBg1Color)
                .padding(.horizontal, 5)
        }
    }
}

private struct SocketRowView: View {
    let sock: SocketEntry
    let isProtected: Bool
    let isCompact: Bool
    let theme: DotfilesThemePalette
    let onInspect: () -> Void
    let onRequestKill: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stateSemantic: DotfilesSemanticColor = sock.state == "LISTEN" ? .green : (sock.state == "ACTIVE" ? .aqua : .blue)
        let stateIcon: String = sock.state == "LISTEN" ? "dot.radiowaves.left.and.right" : (sock.state == "ACTIVE" ? "bolt.fill" : "link")

        HStack(spacing: 8) {
            Text(sock.endpoint)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(1)
                .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)

            if !isCompact {
                Text(sock.proto)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 48, alignment: .leading)
            }

            CCStatusPill(sock.state, semantic: stateSemantic, systemImage: stateIcon, theme: theme)
                .frame(width: isCompact ? 94 : 102, alignment: .leading)

            Text(sock.processName)
                .font(.system(size: 12))
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(1)
                .frame(minWidth: 80, maxWidth: isCompact ? 110 : 130, alignment: .leading)

            if !isCompact {
                Text("\(sock.pid)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 52, alignment: .trailing)
            }

            HStack(spacing: isCompact ? 4 : 6) {
                CCActionButton(
                    title: "Inspect",
                    style: .secondary,
                    size: .compact,
                    theme: theme,
                    action: onInspect
                )
                CCActionButton(
                    title: "Kill Owner",
                    style: .destructive,
                    size: .compact,
                    isDisabled: isProtected,
                    theme: theme,
                    action: onRequestKill
                )
                .help(isProtected ? "Protected system process" : "Confirm force kill (SIGKILL) for \(sock.processName) (PID \(sock.pid))")
            }
            .frame(width: isCompact ? 150 : 158, alignment: .trailing)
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
