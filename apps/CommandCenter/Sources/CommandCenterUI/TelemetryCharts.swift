import Accessibility
import CommandCenterCore
import SwiftUI

// MARK: - Local Chart Hover Holder (No SwiftUI State Macro)

@MainActor
private final class ChartHoverModel: ObservableObject {
    @Published var hoverX: CGFloat? = nil
}

// MARK: - CPU & Memory Telemetry Chart

public struct CPUMemoryChartView: View, AXChartDescriptorRepresentable {
    let cpuValues: [Double]
    let memValues: [Double]
    let timestamps: [Date]
    let totalMemoryGB: Double
    let showCPU: Bool
    let showMem: Bool
    let isPaused: Bool
    let theme: DotfilesThemePalette

    @StateObject private var hoverModel = ChartHoverModel()

    public init(
        cpuValues: [Double],
        memValues: [Double],
        timestamps: [Date],
        totalMemoryGB: Double,
        showCPU: Bool,
        showMem: Bool,
        isPaused: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.cpuValues = cpuValues
        self.memValues = memValues
        self.timestamps = timestamps
        self.totalMemoryGB = totalMemoryGB
        self.showCPU = showCPU
        self.showMem = showMem
        self.isPaused = isPaused
        self.theme = theme
    }

    public var body: some View {
        let padL: CGFloat = 38
        let padR: CGFloat = 10
        let padT: CGFloat = 10
        let padB: CGFloat = 22
        let sampleCount = min(max(cpuValues.count, memValues.count), timestamps.count)

        VStack(spacing: 6) {
            GeometryReader { geo in
                let plotW = max(1, geo.size.width - padL - padR)
                let plotH = max(1, geo.size.height - padT - padB)
                let hoverIdx = snappedIndex(
                    hoverX: hoverModel.hoverX,
                    padL: padL,
                    plotW: plotW,
                    count: sampleCount
                )

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        drawPlotBackdrop(ctx: &ctx, rect: CGRect(x: padL, y: padT, width: plotW, height: plotH), theme: theme)
                        drawVerticalGuides(ctx: &ctx, padL: padL, padT: padT, plotW: plotW, plotH: plotH, theme: theme)

                        for pct in [0, 25, 50, 75, 100] {
                            let y = padT + plotH * (1.0 - CGFloat(pct) / 100.0)
                            if pct > 0 && pct < 100 {
                                var line = Path()
                                line.move(to: CGPoint(x: padL, y: y))
                                line.addLine(to: CGPoint(x: padL + plotW, y: y))
                                ctx.stroke(
                                    line,
                                    with: .color(theme.bg3Color.opacity(0.42)),
                                    style: StrokeStyle(lineWidth: 1, dash: [2.5, 3.5])
                                )
                            }
                            let text = Text("\(pct)%")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(theme.fgSubtleColor)
                            ctx.draw(text, at: CGPoint(x: padL - 6, y: y), anchor: .trailing)
                        }

                        drawXAxis(
                            ctx: &ctx,
                            timestamps: timestamps,
                            isPaused: isPaused,
                            padL: padL,
                            plotW: plotW,
                            bottomY: size.height - padB + 6,
                            color: theme.fgSubtleColor
                        )

                        if sampleCount >= 2 {
                            if showMem {
                                drawSmoothSeries(
                                    ctx: &ctx,
                                    values: Array(memValues.suffix(sampleCount)),
                                    maxVal: 100,
                                    padL: padL,
                                    padT: padT,
                                    plotW: plotW,
                                    plotH: plotH,
                                    color: theme.blueColor,
                                    dash: [5, 3],
                                    showEndpoint: hoverIdx == nil,
                                    theme: theme
                                )
                            }
                            if showCPU {
                                drawSmoothSeries(
                                    ctx: &ctx,
                                    values: Array(cpuValues.suffix(sampleCount)),
                                    maxVal: 100,
                                    padL: padL,
                                    padT: padT,
                                    plotW: plotW,
                                    plotH: plotH,
                                    color: theme.accentColor,
                                    dash: [],
                                    showEndpoint: hoverIdx == nil,
                                    theme: theme
                                )
                            }

                            if let idx = hoverIdx {
                                let snapX = padL + plotW * (CGFloat(idx) / CGFloat(sampleCount - 1))
                                drawCrosshair(ctx: &ctx, x: snapX, padT: padT, plotH: plotH, theme: theme)
                                if showMem, idx < memValues.count {
                                    let y = valueY(memValues[idx], maxVal: 100, padT: padT, plotH: plotH)
                                    drawSnapDot(ctx: &ctx, at: CGPoint(x: snapX, y: y), color: theme.blueColor, theme: theme)
                                }
                                if showCPU, idx < cpuValues.count {
                                    let y = valueY(cpuValues[idx], maxVal: 100, padT: padT, plotH: plotH)
                                    drawSnapDot(ctx: &ctx, at: CGPoint(x: snapX, y: y), color: theme.accentColor, theme: theme)
                                }
                            }
                        }
                    }

                    if sampleCount < 2 {
                        warmingUpBanner(padL: padL, padT: padT, plotW: plotW, plotH: plotH, isPaused: isPaused, theme: theme)
                    } else if isPaused {
                        pausedBadge(padL: padL, padT: padT, plotW: plotW, theme: theme)
                    }

                    if let idx = hoverIdx, sampleCount >= 2 {
                        let snapX = padL + plotW * (CGFloat(idx) / CGFloat(sampleCount - 1))
                        let timeLabel = formatTooltipTimestamp(timestamps: timestamps, index: idx, isPaused: isPaused)
                        let cpuVal = idx < cpuValues.count ? cpuValues[idx] : 0
                        let memVal = idx < memValues.count ? memValues[idx] : 0
                        let memGB = (totalMemoryGB * memVal) / 100.0
                        let tooltipWidth: CGFloat = 172
                        let posX = tooltipX(snapX: snapX, tooltipWidth: tooltipWidth, containerWidth: geo.size.width, padL: padL)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(timeLabel)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.fgMutedColor)
                            if showCPU {
                                tooltipRow(dot: theme.accentColor, label: "CPU (solid)", value: String(format: "%.1f%%", cpuVal), theme: theme)
                            }
                            if showMem {
                                tooltipRow(dot: theme.blueColor, label: "Mem (dash)", value: String(format: "%.1f%% (%.1fG)", memVal, memGB), theme: theme)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(width: tooltipWidth, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgDimColor.opacity(0.96)))
                        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                        .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.14), radius: 8, y: 3)
                        .position(x: posX, y: padT + 38)
                        .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let location):
                        hoverModel.hoverX = location.x
                    case .ended:
                        hoverModel.hoverX = nil
                    }
                }
            }

            // Inline legend with line style + WCAG-safe text
            HStack(spacing: 14) {
                if showCPU {
                    seriesLegendItem(
                        label: "CPU %",
                        value: String(format: "%.1f%%", cpuValues.last ?? 0),
                        color: theme.accentColor,
                        textColor: theme.fgOnBg1Color,
                        dashed: false,
                        theme: theme
                    )
                }
                if showMem {
                    seriesLegendItem(
                        label: "Memory %",
                        value: String(format: "%.1f%%", memValues.last ?? 0),
                        color: theme.blueColor,
                        textColor: theme.fgOnBg1Color,
                        dashed: true,
                        theme: theme
                    )
                }
                Spacer()
                if sampleCount >= 2 {
                    Text("\(sampleCount) samples")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.fgSubtleColor)
                }
            }
            .padding(.leading, padL)
            .padding(.trailing, padR)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("CPU and Memory Telemetry Chart")
        .accessibilityValue(accessibilitySummary)
        .accessibilityChartDescriptor(self)
    }

    private nonisolated var accessibilitySummary: String {
        guard cpuValues.count >= 2 else {
            return isPaused ? "Paused while collecting baseline" : "Collecting baseline telemetry"
        }
        let latestCPU = cpuValues.last ?? 0
        let peakCPU = cpuValues.max() ?? 0
        let latestMem = memValues.last ?? 0
        let peakMem = memValues.max() ?? 0
        let state = isPaused ? "Paused. " : ""
        return String(
            format: "%@CPU latest %.1f%%, peak %.1f%%. Memory latest %.1f%%, peak %.1f%% across %d samples.",
            state,
            latestCPU,
            peakCPU,
            latestMem,
            peakMem,
            cpuValues.count
        )
    }

    public nonisolated func makeChartDescriptor() -> AXChartDescriptor {
        let count = max(cpuValues.count, memValues.count)
        let xAxis = AXNumericDataAxisDescriptor(
            title: "Sample Index",
            range: 0...Double(max(1, count - 1)),
            gridlinePositions: []
        ) { val in
            "Sample \(Int(val.rounded()) + 1)"
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Utilization",
            range: 0...100,
            gridlinePositions: [0, 25, 50, 75, 100]
        ) { val in
            "\(Int(val.rounded()))%"
        }
        var series: [AXDataSeriesDescriptor] = []
        if showCPU {
            let pts = cpuValues.enumerated().map { AXDataPoint(x: Double($0.offset), y: $0.element) }
            series.append(AXDataSeriesDescriptor(name: "CPU Utilization", isContinuous: true, dataPoints: pts))
        }
        if showMem {
            let pts = memValues.enumerated().map { AXDataPoint(x: Double($0.offset), y: $0.element) }
            series.append(AXDataSeriesDescriptor(name: "Memory Utilization", isContinuous: true, dataPoints: pts))
        }
        return AXChartDescriptor(
            title: "CPU & Memory Telemetry",
            summary: accessibilitySummary,
            xAxis: xAxis,
            yAxis: yAxis,
            series: series
        )
    }
}

// MARK: - Network Throughput Chart (Mbps)

public struct NetworkThroughputChartView: View, AXChartDescriptorRepresentable {
    let downMbpsValues: [Double]
    let upMbpsValues: [Double]
    let timestamps: [Date]
    let showDown: Bool
    let showUp: Bool
    let isPaused: Bool
    let theme: DotfilesThemePalette

    @StateObject private var hoverModel = ChartHoverModel()

    public init(
        downMbpsValues: [Double],
        upMbpsValues: [Double],
        timestamps: [Date],
        showDown: Bool,
        showUp: Bool,
        isPaused: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.downMbpsValues = downMbpsValues
        self.upMbpsValues = upMbpsValues
        self.timestamps = timestamps
        self.showDown = showDown
        self.showUp = showUp
        self.isPaused = isPaused
        self.theme = theme
    }

    public var body: some View {
        let padL: CGFloat = 68
        let padR: CGFloat = 10
        let padT: CGFloat = 10
        let padB: CGFloat = 22
        let sampleCount = min(max(downMbpsValues.count, upMbpsValues.count), timestamps.count)

        let peakDown = showDown ? (downMbpsValues.max() ?? 0) : 0
        let peakUp = showUp ? (upMbpsValues.max() ?? 0) : 0
        let yMax = TelemetryRingBuffer.niceMbpsUpperBound(for: max(peakDown, peakUp))

        VStack(spacing: 6) {
            GeometryReader { geo in
                let plotW = max(1, geo.size.width - padL - padR)
                let plotH = max(1, geo.size.height - padT - padB)
                let hoverIdx = snappedIndex(
                    hoverX: hoverModel.hoverX,
                    padL: padL,
                    plotW: plotW,
                    count: sampleCount
                )

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        drawPlotBackdrop(ctx: &ctx, rect: CGRect(x: padL, y: padT, width: plotW, height: plotH), theme: theme)
                        drawVerticalGuides(ctx: &ctx, padL: padL, padT: padT, plotW: plotW, plotH: plotH, theme: theme)

                        for frac in [0.0, 0.25, 0.5, 0.75, 1.0] {
                            let y = padT + plotH * (1.0 - CGFloat(frac))
                            if frac > 0.0 && frac < 1.0 {
                                var line = Path()
                                line.move(to: CGPoint(x: padL, y: y))
                                line.addLine(to: CGPoint(x: padL + plotW, y: y))
                                ctx.stroke(
                                    line,
                                    with: .color(theme.bg3Color.opacity(0.42)),
                                    style: StrokeStyle(lineWidth: 1, dash: [2.5, 3.5])
                                )
                            }

                            let val = Int((yMax * frac).rounded())
                            let labelStr = frac == 0.0 ? "0" : "\(val) Mbps"
                            let text = Text(labelStr)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(theme.fgSubtleColor)
                            ctx.draw(text, at: CGPoint(x: padL - 6, y: y), anchor: .trailing)
                        }

                        drawXAxis(
                            ctx: &ctx,
                            timestamps: timestamps,
                            isPaused: isPaused,
                            padL: padL,
                            plotW: plotW,
                            bottomY: size.height - padB + 6,
                            color: theme.fgSubtleColor
                        )

                        if sampleCount >= 2 {
                            if showUp {
                                drawSmoothSeries(
                                    ctx: &ctx,
                                    values: Array(upMbpsValues.suffix(sampleCount)),
                                    maxVal: yMax,
                                    padL: padL,
                                    padT: padT,
                                    plotW: plotW,
                                    plotH: plotH,
                                    color: theme.purpleColor,
                                    dash: [5, 3],
                                    showEndpoint: hoverIdx == nil,
                                    theme: theme
                                )
                            }
                            if showDown {
                                drawSmoothSeries(
                                    ctx: &ctx,
                                    values: Array(downMbpsValues.suffix(sampleCount)),
                                    maxVal: yMax,
                                    padL: padL,
                                    padT: padT,
                                    plotW: plotW,
                                    plotH: plotH,
                                    color: theme.aquaColor,
                                    dash: [],
                                    showEndpoint: hoverIdx == nil,
                                    theme: theme
                                )
                            }

                            if let idx = hoverIdx {
                                let snapX = padL + plotW * (CGFloat(idx) / CGFloat(sampleCount - 1))
                                drawCrosshair(ctx: &ctx, x: snapX, padT: padT, plotH: plotH, theme: theme)
                                if showUp, idx < upMbpsValues.count {
                                    let y = valueY(upMbpsValues[idx], maxVal: yMax, padT: padT, plotH: plotH)
                                    drawSnapDot(ctx: &ctx, at: CGPoint(x: snapX, y: y), color: theme.purpleColor, theme: theme)
                                }
                                if showDown, idx < downMbpsValues.count {
                                    let y = valueY(downMbpsValues[idx], maxVal: yMax, padT: padT, plotH: plotH)
                                    drawSnapDot(ctx: &ctx, at: CGPoint(x: snapX, y: y), color: theme.aquaColor, theme: theme)
                                }
                            }
                        }
                    }

                    if sampleCount < 2 {
                        warmingUpBanner(padL: padL, padT: padT, plotW: plotW, plotH: plotH, isPaused: isPaused, theme: theme)
                    } else if isPaused {
                        pausedBadge(padL: padL, padT: padT, plotW: plotW, theme: theme)
                    }

                    if let idx = hoverIdx, sampleCount >= 2 {
                        let snapX = padL + plotW * (CGFloat(idx) / CGFloat(sampleCount - 1))
                        let timeLabel = formatTooltipTimestamp(timestamps: timestamps, index: idx, isPaused: isPaused)
                        let downVal = idx < downMbpsValues.count ? downMbpsValues[idx] : 0
                        let upVal = idx < upMbpsValues.count ? upMbpsValues[idx] : 0
                        let tooltipWidth: CGFloat = 172
                        let posX = tooltipX(snapX: snapX, tooltipWidth: tooltipWidth, containerWidth: geo.size.width, padL: padL)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(timeLabel)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.fgMutedColor)
                            if showDown {
                                tooltipRow(dot: theme.aquaColor, label: "Down (solid)", value: ByteFormatters.mbps(downVal), theme: theme)
                            }
                            if showUp {
                                tooltipRow(dot: theme.purpleColor, label: "Up (dash)", value: ByteFormatters.mbps(upVal), theme: theme)
                            }
                            if showDown && showUp {
                                Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
                                HStack {
                                    Text("Total")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(theme.fgMutedColor)
                                    Spacer()
                                    Text(ByteFormatters.mbps(downVal + upVal))
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(theme.fgOnBgDimColor)
                                }
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(width: tooltipWidth, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgDimColor.opacity(0.96)))
                        .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                        .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.14), radius: 8, y: 3)
                        .position(x: posX, y: padT + 44)
                        .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let location):
                        hoverModel.hoverX = location.x
                    case .ended:
                        hoverModel.hoverX = nil
                    }
                }
            }

            HStack(spacing: 14) {
                if showDown {
                    seriesLegendItem(
                        label: "Download ↓",
                        value: ByteFormatters.mbps(downMbpsValues.last ?? 0),
                        color: theme.aquaColor,
                        textColor: theme.fgOnBg1Color,
                        dashed: false,
                        theme: theme
                    )
                }
                if showUp {
                    seriesLegendItem(
                        label: "Upload ↑",
                        value: ByteFormatters.mbps(upMbpsValues.last ?? 0),
                        color: theme.purpleColor,
                        textColor: theme.fgOnBg1Color,
                        dashed: true,
                        theme: theme
                    )
                }
                Spacer()
                if sampleCount >= 2 {
                    Text("\(sampleCount) samples")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.fgSubtleColor)
                }
            }
            .padding(.leading, padL)
            .padding(.trailing, padR)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Network Throughput Chart")
        .accessibilityValue(accessibilitySummary)
        .accessibilityChartDescriptor(self)
    }

    private nonisolated var accessibilitySummary: String {
        guard downMbpsValues.count >= 2 else {
            return isPaused ? "Paused while collecting baseline" : "Collecting baseline network throughput"
        }
        let latestDown = downMbpsValues.last ?? 0
        let peakDown = downMbpsValues.max() ?? 0
        let latestUp = upMbpsValues.last ?? 0
        let peakUp = upMbpsValues.max() ?? 0
        let state = isPaused ? "Paused. " : ""
        return String(
            format: "%@Download latest %.1f Mbps, peak %.1f Mbps. Upload latest %.1f Mbps, peak %.1f Mbps.",
            state,
            latestDown,
            peakDown,
            latestUp,
            peakUp
        )
    }

    public nonisolated func makeChartDescriptor() -> AXChartDescriptor {
        let count = max(downMbpsValues.count, upMbpsValues.count)
        let peak = max(downMbpsValues.max() ?? 0, upMbpsValues.max() ?? 0)
        let yMax = TelemetryRingBuffer.niceMbpsUpperBound(for: peak)
        let xAxis = AXNumericDataAxisDescriptor(
            title: "Sample Index",
            range: 0...Double(max(1, count - 1)),
            gridlinePositions: []
        ) { val in
            "Sample \(Int(val.rounded()) + 1)"
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Throughput (Mbps)",
            range: 0...yMax,
            gridlinePositions: [0, yMax * 0.25, yMax * 0.5, yMax * 0.75, yMax]
        ) { val in
            String(format: "%.1f Mbps", val)
        }
        var series: [AXDataSeriesDescriptor] = []
        if showDown {
            let pts = downMbpsValues.enumerated().map { AXDataPoint(x: Double($0.offset), y: $0.element) }
            series.append(AXDataSeriesDescriptor(name: "Download Mbps", isContinuous: true, dataPoints: pts))
        }
        if showUp {
            let pts = upMbpsValues.enumerated().map { AXDataPoint(x: Double($0.offset), y: $0.element) }
            series.append(AXDataSeriesDescriptor(name: "Upload Mbps", isContinuous: true, dataPoints: pts))
        }
        return AXChartDescriptor(
            title: "Network Throughput",
            summary: accessibilitySummary,
            xAxis: xAxis,
            yAxis: yAxis,
            series: series
        )
    }
}

// MARK: - Process Inspector Sparkline

public struct ProcessSparklineView: View, AXChartDescriptorRepresentable {
    let values: [Double]
    let color: Color
    let theme: DotfilesThemePalette

    @StateObject private var hoverModel = ChartHoverModel()

    public init(
        values: [Double],
        color: Color,
        theme: DotfilesThemePalette
    ) {
        self.values = values
        self.color = color
        self.theme = theme
    }

    public var body: some View {
        let maxVal = max(20.0, (values.max() ?? 0) * 1.18)
        let padL: CGFloat = 32
        let padR: CGFloat = 4
        let padT: CGFloat = 6
        let padB: CGFloat = 16

        GeometryReader { geo in
            let plotW = max(1, geo.size.width - padL - padR)
            let plotH = max(1, geo.size.height - padT - padB)
            let hoverIdx = snappedIndex(
                hoverX: hoverModel.hoverX,
                padL: padL,
                plotW: plotW,
                count: values.count
            )

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    drawPlotBackdrop(ctx: &ctx, rect: CGRect(x: padL, y: padT, width: plotW, height: plotH), theme: theme)

                    let topLabel = Text("\(Int(maxVal.rounded()))%")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(theme.fgSubtleColor)
                    ctx.draw(topLabel, at: CGPoint(x: padL - 4, y: padT + 4), anchor: .trailing)

                    let bottomLabel = Text("0%")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(theme.fgSubtleColor)
                    ctx.draw(bottomLabel, at: CGPoint(x: padL - 4, y: padT + plotH), anchor: .trailing)

                    let midY = padT + plotH * 0.5
                    var mid = Path()
                    mid.move(to: CGPoint(x: padL, y: midY))
                    mid.addLine(to: CGPoint(x: padL + plotW, y: midY))
                    ctx.stroke(mid, with: .color(theme.bg3Color.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

                    let span = max(1, values.count - 1)
                    let leftTick = Text(values.count >= 2 ? "-\(span)s" : "")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(theme.fgSubtleColor)
                    ctx.draw(leftTick, at: CGPoint(x: padL, y: size.height - padB + 3), anchor: .topLeading)

                    let rightTick = Text(values.count >= 2 ? "Now" : "")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(theme.fgSubtleColor)
                    ctx.draw(rightTick, at: CGPoint(x: padL + plotW, y: size.height - padB + 3), anchor: .topTrailing)

                    if values.count >= 2 {
                        drawSmoothSeries(
                            ctx: &ctx,
                            values: values,
                            maxVal: maxVal,
                            padL: padL,
                            padT: padT,
                            plotW: plotW,
                            plotH: plotH,
                            color: color,
                            dash: [],
                            showEndpoint: hoverIdx == nil,
                            theme: theme
                        )

                        if let idx = hoverIdx {
                            let snapX = padL + plotW * (CGFloat(idx) / CGFloat(values.count - 1))
                            drawCrosshair(ctx: &ctx, x: snapX, padT: padT, plotH: plotH, theme: theme)
                            let y = valueY(values[idx], maxVal: maxVal, padT: padT, plotH: plotH)
                            drawSnapDot(ctx: &ctx, at: CGPoint(x: snapX, y: y), color: color, theme: theme)
                        }
                    }
                }

                if values.count < 2 {
                    Text("Collecting CPU samples…")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(width: plotW, height: plotH)
                        .offset(x: padL, y: padT)
                        .allowsHitTesting(false)
                }

                if let idx = hoverIdx, values.count >= 2 {
                    let snapX = padL + plotW * (CGFloat(idx) / CGFloat(values.count - 1))
                    let secondsAgo = max(0, (values.count - 1) - idx)
                    let timeLabel = secondsAgo == 0 ? "Now" : "-\(secondsAgo)s"
                    let val = values[idx]
                    let tooltipWidth: CGFloat = 104
                    let posX = tooltipX(snapX: snapX, tooltipWidth: tooltipWidth, containerWidth: geo.size.width, padL: padL)

                    HStack(spacing: 5) {
                        Text(timeLabel)
                            .foregroundStyle(theme.fgMutedColor)
                        Text(String(format: "%.1f%%", val))
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.fgOnBgDimColor)
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .frame(width: tooltipWidth)
                    .background(Capsule().fill(theme.bgDimColor.opacity(0.96)))
                    .overlay(Capsule().strokeBorder(theme.cardBorderColor, lineWidth: 1))
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.30 : 0.12), radius: 5, y: 2)
                    .position(x: posX, y: 14)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    hoverModel.hoverX = location.x
                case .ended:
                    hoverModel.hoverX = nil
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Process Live CPU Sparkline")
        .accessibilityValue(accessibilitySummary)
        .accessibilityChartDescriptor(self)
    }

    private nonisolated var accessibilitySummary: String {
        guard values.count >= 2 else {
            return "Collecting process CPU samples"
        }
        return String(
            format: "Latest %.1f%%, peak %.1f%% across %d samples.",
            values.last ?? 0,
            values.max() ?? 0,
            values.count
        )
    }

    public nonisolated func makeChartDescriptor() -> AXChartDescriptor {
        let maxVal = max(20.0, (values.max() ?? 0) * 1.18)
        let xAxis = AXNumericDataAxisDescriptor(
            title: "Sample",
            range: 0...Double(max(1, values.count - 1)),
            gridlinePositions: []
        ) { val in
            "Sample \(Int(val.rounded()) + 1)"
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: "CPU %",
            range: 0...maxVal,
            gridlinePositions: [0, maxVal * 0.5, maxVal]
        ) { val in
            String(format: "%.1f%%", val)
        }
        let pts = values.enumerated().map { AXDataPoint(x: Double($0.offset), y: $0.element) }
        return AXChartDescriptor(
            title: "Process Live CPU",
            summary: accessibilitySummary,
            xAxis: xAxis,
            yAxis: yAxis,
            series: [AXDataSeriesDescriptor(name: "CPU %", isContinuous: true, dataPoints: pts)]
        )
    }
}

// MARK: - Shared Rendering & Geometry Helpers

@MainActor
private func seriesLegendItem(
    label: String,
    value: String,
    color: Color,
    textColor: Color,
    dashed: Bool,
    theme: DotfilesThemePalette
) -> some View {
    HStack(spacing: 6) {
        Canvas { ctx, size in
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height * 0.5))
            line.addLine(to: CGPoint(x: size.width, y: size.height * 0.5))
            ctx.stroke(
                line,
                with: .color(color),
                style: StrokeStyle(
                    lineWidth: 2,
                    lineCap: .round,
                    dash: dashed ? [4, 2.5] : []
                )
            )
        }
        .frame(width: 16, height: 10)

        Text(label)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(theme.fgMutedColor)

        Text(value)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(textColor)
    }
}

@MainActor
private func warmingUpBanner(
    padL: CGFloat,
    padT: CGFloat,
    plotW: CGFloat,
    plotH: CGFloat,
    isPaused: Bool,
    theme: DotfilesThemePalette
) -> some View {
    HStack(spacing: 6) {
        Image(systemName: isPaused ? "pause.circle" : "waveform.path.ecg")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(theme.fgMutedColor)
        Text(isPaused ? "Sampling paused · Resume (⌘P) to collect baseline" : "Collecting baseline…")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(theme.fgMutedColor)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(Capsule().fill(theme.bgDimColor.opacity(0.9)))
    .overlay(Capsule().strokeBorder(theme.cardBorderColor, lineWidth: 1))
    .frame(width: plotW, height: plotH)
    .offset(x: padL, y: padT)
    .allowsHitTesting(false)
}

@MainActor
private func pausedBadge(
    padL: CGFloat,
    padT: CGFloat,
    plotW: CGFloat,
    theme: DotfilesThemePalette
) -> some View {
    HStack {
        Spacer()
        DotfilesStatusPill("Paused", semantic: .yellow, systemImage: "pause.fill", theme: theme)
    }
    .frame(width: max(1, plotW - 12))
    .offset(x: padL + 6, y: padT + 6)
    .allowsHitTesting(false)
}

@MainActor
private func tooltipRow(dot: Color, label: String, value: String, theme: DotfilesThemePalette) -> some View {
    HStack(spacing: 5) {
        Circle()
            .fill(dot)
            .frame(width: 6, height: 6)
        Text(label)
            .font(.system(size: 10.5))
            .foregroundStyle(theme.fgMutedColor)
        Spacer(minLength: 4)
        Text(value)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(theme.fgOnBgDimColor)
            .lineLimit(1)
    }
}

private func snappedIndex(hoverX: CGFloat?, padL: CGFloat, plotW: CGFloat, count: Int) -> Int? {
    guard let hoverX, count >= 2, plotW > 0 else { return nil }
    let rawFrac = (hoverX - padL) / plotW
    guard rawFrac >= -0.02 && rawFrac <= 1.02 else { return nil }
    let clamped = min(1.0, max(0.0, rawFrac))
    return Int((clamped * CGFloat(count - 1)).rounded())
}

private func tooltipX(snapX: CGFloat, tooltipWidth: CGFloat, containerWidth: CGFloat, padL: CGFloat) -> CGFloat {
    let margin: CGFloat = 10
    let half = tooltipWidth * 0.5
    let candidateRight = snapX + margin + half
    if candidateRight + half <= containerWidth - 4 {
        return candidateRight
    }
    let candidateLeft = snapX - margin - half
    return max(padL + half, candidateLeft)
}

private func valueY(_ value: Double, maxVal: Double, padT: CGFloat, plotH: CGFloat) -> CGFloat {
    let frac = CGFloat(min(1.0, max(0.0, maxVal > 0 ? value / maxVal : 0)))
    return padT + plotH * (1.0 - frac)
}

private func drawPlotBackdrop(ctx: inout GraphicsContext, rect: CGRect, theme: DotfilesThemePalette) {
    let path = Path(roundedRect: rect, cornerRadius: 6, style: .continuous)
    ctx.fill(path, with: .color(theme.bgColor.opacity(theme.isDark ? 0.50 : 0.72)))
    ctx.stroke(path, with: .color(theme.subtleDividerColor), lineWidth: 1)
}

private func drawVerticalGuides(ctx: inout GraphicsContext, padL: CGFloat, padT: CGFloat, plotW: CGFloat, plotH: CGFloat, theme: DotfilesThemePalette) {
    for frac in [0.33, 0.66] as [CGFloat] {
        let x = padL + plotW * frac
        var guide = Path()
        guide.move(to: CGPoint(x: x, y: padT))
        guide.addLine(to: CGPoint(x: x, y: padT + plotH))
        ctx.stroke(
            guide,
            with: .color(theme.bg3Color.opacity(0.24)),
            style: StrokeStyle(lineWidth: 1, dash: [2, 4])
        )
    }
}

private func drawCrosshair(ctx: inout GraphicsContext, x: CGFloat, padT: CGFloat, plotH: CGFloat, theme: DotfilesThemePalette) {
    var line = Path()
    line.move(to: CGPoint(x: x, y: padT))
    line.addLine(to: CGPoint(x: x, y: padT + plotH))
    ctx.stroke(line, with: .color(theme.fgColor.opacity(0.32)), lineWidth: 1)
}

private func drawSnapDot(ctx: inout GraphicsContext, at pt: CGPoint, color: Color, theme: DotfilesThemePalette) {
    let halo = CGRect(x: pt.x - 6.5, y: pt.y - 6.5, width: 13, height: 13)
    ctx.fill(Path(ellipseIn: halo), with: .color(color.opacity(0.26)))
    let ring = CGRect(x: pt.x - 4.2, y: pt.y - 4.2, width: 8.4, height: 8.4)
    ctx.fill(Path(ellipseIn: ring), with: .color(theme.bgColor))
    let core = CGRect(x: pt.x - 3.0, y: pt.y - 3.0, width: 6.0, height: 6.0)
    ctx.fill(Path(ellipseIn: core), with: .color(color))
}

private let chartClockFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    return formatter
}()

private func formatTooltipTimestamp(timestamps: [Date], index: Int, isPaused: Bool) -> String {
    guard index >= 0, index < timestamps.count, let last = timestamps.last else {
        return isPaused ? "Paused" : "Now"
    }
    let sampleDate = timestamps[index]
    let clock = chartClockFormatter.string(from: sampleDate)
    let delta = Int(max(0, last.timeIntervalSince(sampleDate)).rounded())
    if delta == 0 {
        return isPaused ? "\(clock) · Paused" : "\(clock) · Now"
    }
    return "\(clock) (-\(delta)s)"
}

private func drawXAxis(
    ctx: inout GraphicsContext,
    timestamps: [Date],
    isPaused: Bool,
    padL: CGFloat,
    plotW: CGFloat,
    bottomY: CGFloat,
    color: Color
) {
    guard timestamps.count >= 2, let last = timestamps.last else { return }

    let fracs: [(Double, UnitPoint)] = [
        (0.0, .topLeading),
        (0.33, .top),
        (0.66, .top),
        (1.0, .topTrailing)
    ]

    for (frac, anchor) in fracs {
        let idx = min(timestamps.count - 1, max(0, Int((frac * Double(timestamps.count - 1)).rounded())))
        let sampleDate = timestamps[idx]
        let delta = Int(max(0, last.timeIntervalSince(sampleDate)).rounded())
        let label: String
        if frac == 1.0 {
            label = isPaused ? chartClockFormatter.string(from: last) : "Now"
        } else if isPaused && frac == 0.0 {
            label = chartClockFormatter.string(from: sampleDate)
        } else {
            label = delta == 0 ? (isPaused ? chartClockFormatter.string(from: sampleDate) : "Now") : "-\(delta)s"
        }

        let x = padL + plotW * CGFloat(frac)
        let text = Text(label)
            .font(.system(size: 10, design: .monospaced))
            .foregroundColor(color)
        ctx.draw(text, at: CGPoint(x: x, y: bottomY), anchor: anchor)
    }
}

/// Builds a Fritsch-Carlson monotonic cubic Hermite spline path that stays smooth without overshooting.
private func monotonicCurvePath(points: [CGPoint]) -> Path {
    var path = Path()
    guard let first = points.first else { return path }
    path.move(to: first)
    let n = points.count
    if n == 1 { return path }
    if n == 2 {
        path.addLine(to: points[1])
        return path
    }

    var dx = [CGFloat](repeating: 0, count: n - 1)
    var m = [CGFloat](repeating: 0, count: n - 1)
    for i in 0..<(n - 1) {
        let dxi = points[i + 1].x - points[i].x
        dx[i] = dxi
        m[i] = dxi != 0 ? (points[i + 1].y - points[i].y) / dxi : 0
    }

    var tangents = [CGFloat](repeating: 0, count: n)
    tangents[0] = m[0]
    tangents[n - 1] = m[n - 2]
    for i in 1..<(n - 1) {
        if m[i - 1] * m[i] <= 0 {
            tangents[i] = 0
        } else {
            tangents[i] = (m[i - 1] + m[i]) * 0.5
        }
    }

    // Clamp tangents to preserve monotonicity
    for i in 0..<(n - 1) {
        if m[i] == 0 {
            tangents[i] = 0
            tangents[i + 1] = 0
        } else {
            let a = tangents[i] / m[i]
            let b = tangents[i + 1] / m[i]
            let mag = a * a + b * b
            if mag > 9.0 {
                let tau = 3.0 / sqrt(mag)
                tangents[i] = tau * a * m[i]
                tangents[i + 1] = tau * b * m[i]
            }
        }
    }

    for i in 0..<(n - 1) {
        let h = dx[i]
        let p0 = points[i]
        let p1 = points[i + 1]
        let cp1 = CGPoint(x: p0.x + h / 3.0, y: p0.y + tangents[i] * h / 3.0)
        let cp2 = CGPoint(x: p1.x - h / 3.0, y: p1.y - tangents[i + 1] * h / 3.0)
        path.addCurve(to: p1, control1: cp1, control2: cp2)
    }
    return path
}

private func drawSmoothSeries(
    ctx: inout GraphicsContext,
    values: [Double],
    maxVal: Double,
    padL: CGFloat,
    padT: CGFloat,
    plotW: CGFloat,
    plotH: CGFloat,
    color: Color,
    dash: [CGFloat],
    showEndpoint: Bool,
    theme: DotfilesThemePalette
) {
    guard values.count >= 2, maxVal > 0 else { return }

    var pts: [CGPoint] = []
    pts.reserveCapacity(values.count)
    for (i, val) in values.enumerated() {
        let fracX = CGFloat(i) / CGFloat(values.count - 1)
        let x = padL + fracX * plotW
        let y = valueY(val, maxVal: maxVal, padT: padT, plotH: plotH)
        pts.append(CGPoint(x: x, y: y))
    }

    let strokePath = monotonicCurvePath(points: pts)
    guard let lastPoint = pts.last else { return }

    var fillPath = strokePath
    fillPath.addLine(to: CGPoint(x: padL + plotW, y: padT + plotH))
    fillPath.addLine(to: CGPoint(x: padL, y: padT + plotH))
    fillPath.closeSubpath()

    let gradient = Gradient(stops: [
        .init(color: color.opacity(theme.isDark ? 0.24 : 0.18), location: 0.0),
        .init(color: color.opacity(theme.isDark ? 0.06 : 0.05), location: 0.65),
        .init(color: color.opacity(0.0), location: 1.0)
    ])
    ctx.fill(
        fillPath,
        with: .linearGradient(
            gradient,
            startPoint: CGPoint(x: 0, y: padT),
            endPoint: CGPoint(x: 0, y: padT + plotH)
        )
    )

    // Subtle soft glow under crisp main stroke
    ctx.stroke(
        strokePath,
        with: .color(color.opacity(theme.isDark ? 0.16 : 0.10)),
        style: StrokeStyle(lineWidth: 4.0, lineCap: .round, lineJoin: .round, dash: dash)
    )
    ctx.stroke(
        strokePath,
        with: .color(color),
        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round, dash: dash)
    )

    if showEndpoint {
        drawSnapDot(ctx: &ctx, at: lastPoint, color: color, theme: theme)
    }
}
