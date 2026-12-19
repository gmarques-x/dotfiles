import CommandCenterCore
import SwiftUI

// MARK: - CPU & Memory Telemetry Chart

public struct CPUMemoryChartView: View {
    @Bindable var store: CommandCenterStore
    let chartID: String
    let cpuValues: [Double]
    let memValues: [Double]
    let totalMemoryGB: Double
    let showCPU: Bool
    let showMem: Bool
    let theme: DotfilesThemePalette

    public init(
        store: CommandCenterStore,
        chartID: String,
        cpuValues: [Double],
        memValues: [Double],
        totalMemoryGB: Double,
        showCPU: Bool,
        showMem: Bool,
        theme: DotfilesThemePalette
    ) {
        self.store = store
        self.chartID = chartID
        self.cpuValues = cpuValues
        self.memValues = memValues
        self.totalMemoryGB = totalMemoryGB
        self.showCPU = showCPU
        self.showMem = showMem
        self.theme = theme
    }

    public var body: some View {
        let padL: CGFloat = 38
        let padR: CGFloat = 10
        let padT: CGFloat = 10
        let padB: CGFloat = 22
        let sampleCount = max(cpuValues.count, memValues.count)

        GeometryReader { geo in
            let plotW = max(1, geo.size.width - padL - padR)
            let plotH = max(1, geo.size.height - padT - padB)
            let hoverIdx = snappedIndex(
                hoverX: store.chartHoverX[chartID],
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
                            .foregroundColor(theme.grey2Color)
                        ctx.draw(text, at: CGPoint(x: padL - 6, y: y), anchor: .trailing)
                    }

                    drawXAxis(ctx: &ctx, padL: padL, plotW: plotW, bottomY: size.height - padB + 6, color: theme.grey2Color)

                    if showMem {
                        drawSmoothSeries(
                            ctx: &ctx,
                            values: memValues,
                            maxVal: 100,
                            padL: padL,
                            padT: padT,
                            plotW: plotW,
                            plotH: plotH,
                            color: theme.blueColor,
                            showEndpoint: hoverIdx == nil,
                            theme: theme
                        )
                    }
                    if showCPU {
                        drawSmoothSeries(
                            ctx: &ctx,
                            values: cpuValues,
                            maxVal: 100,
                            padL: padL,
                            padT: padT,
                            plotW: plotW,
                            plotH: plotH,
                            color: theme.accentColor,
                            showEndpoint: hoverIdx == nil,
                            theme: theme
                        )
                    }

                    if let idx = hoverIdx, sampleCount >= 2 {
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

                if let idx = hoverIdx, sampleCount >= 2 {
                    let snapX = padL + plotW * (CGFloat(idx) / CGFloat(sampleCount - 1))
                    let secondsAgo = max(0, (sampleCount - 1) - idx)
                    let timeLabel = secondsAgo == 0 ? "Now" : "\(secondsAgo)s ago"
                    let cpuVal = idx < cpuValues.count ? cpuValues[idx] : 0
                    let memVal = idx < memValues.count ? memValues[idx] : 0
                    let memGB = (totalMemoryGB * memVal) / 100.0
                    let tooltipWidth: CGFloat = 158
                    let posX = tooltipX(snapX: snapX, tooltipWidth: tooltipWidth, containerWidth: geo.size.width, padL: padL)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(timeLabel)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                        if showCPU {
                            tooltipRow(dot: theme.accentColor, label: "CPU", value: String(format: "%.1f%%", cpuVal), theme: theme)
                        }
                        if showMem {
                            tooltipRow(dot: theme.blueColor, label: "Mem", value: String(format: "%.1f%% (%.1fG)", memVal, memGB), theme: theme)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(width: tooltipWidth, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.bgDimColor.opacity(0.96)))
                    .overlay(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.14), radius: 8, y: 3)
                    .position(x: posX, y: padT + 36)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    store.chartHoverX[chartID] = location.x
                case .ended:
                    store.chartHoverX.removeValue(forKey: chartID)
                }
            }
        }
    }
}

// MARK: - Network Throughput Chart (Mbps)

public struct NetworkThroughputChartView: View {
    @Bindable var store: CommandCenterStore
    let chartID: String
    let downMbpsValues: [Double]
    let upMbpsValues: [Double]
    let showDown: Bool
    let showUp: Bool
    let theme: DotfilesThemePalette

    public init(
        store: CommandCenterStore,
        chartID: String,
        downMbpsValues: [Double],
        upMbpsValues: [Double],
        showDown: Bool,
        showUp: Bool,
        theme: DotfilesThemePalette
    ) {
        self.store = store
        self.chartID = chartID
        self.downMbpsValues = downMbpsValues
        self.upMbpsValues = upMbpsValues
        self.showDown = showDown
        self.showUp = showUp
        self.theme = theme
    }

    public var body: some View {
        let padL: CGFloat = 58
        let padR: CGFloat = 10
        let padT: CGFloat = 10
        let padB: CGFloat = 22
        let sampleCount = max(downMbpsValues.count, upMbpsValues.count)

        let peakDown = showDown ? (downMbpsValues.max() ?? 0) : 0
        let peakUp = showUp ? (upMbpsValues.max() ?? 0) : 0
        let yMax = TelemetryRingBuffer.niceMbpsUpperBound(for: max(peakDown, peakUp))

        GeometryReader { geo in
            let plotW = max(1, geo.size.width - padL - padR)
            let plotH = max(1, geo.size.height - padT - padB)
            let hoverIdx = snappedIndex(
                hoverX: store.chartHoverX[chartID],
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
                        let labelStr = frac == 0.0 ? "0" : "\(val) Mb"
                        let text = Text(labelStr)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(theme.grey2Color)
                        ctx.draw(text, at: CGPoint(x: padL - 6, y: y), anchor: .trailing)
                    }

                    drawXAxis(ctx: &ctx, padL: padL, plotW: plotW, bottomY: size.height - padB + 6, color: theme.grey2Color)

                    if showUp {
                        drawSmoothSeries(
                            ctx: &ctx,
                            values: upMbpsValues,
                            maxVal: yMax,
                            padL: padL,
                            padT: padT,
                            plotW: plotW,
                            plotH: plotH,
                            color: theme.purpleColor,
                            showEndpoint: hoverIdx == nil,
                            theme: theme
                        )
                    }
                    if showDown {
                        drawSmoothSeries(
                            ctx: &ctx,
                            values: downMbpsValues,
                            maxVal: yMax,
                            padL: padL,
                            padT: padT,
                            plotW: plotW,
                            plotH: plotH,
                            color: theme.aquaColor,
                            showEndpoint: hoverIdx == nil,
                            theme: theme
                        )
                    }

                    if let idx = hoverIdx, sampleCount >= 2 {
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

                if let idx = hoverIdx, sampleCount >= 2 {
                    let snapX = padL + plotW * (CGFloat(idx) / CGFloat(sampleCount - 1))
                    let secondsAgo = max(0, (sampleCount - 1) - idx)
                    let timeLabel = secondsAgo == 0 ? "Now" : "\(secondsAgo)s ago"
                    let downVal = idx < downMbpsValues.count ? downMbpsValues[idx] : 0
                    let upVal = idx < upMbpsValues.count ? upMbpsValues[idx] : 0
                    let tooltipWidth: CGFloat = 152
                    let posX = tooltipX(snapX: snapX, tooltipWidth: tooltipWidth, containerWidth: geo.size.width, padL: padL)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(timeLabel)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.grey2Color)
                        if showDown {
                            tooltipRow(dot: theme.aquaColor, label: "Down", value: ByteFormatters.mbps(downVal), theme: theme)
                        }
                        if showUp {
                            tooltipRow(dot: theme.purpleColor, label: "Up", value: ByteFormatters.mbps(upVal), theme: theme)
                        }
                        if showDown && showUp {
                            Rectangle().fill(theme.subtleDividerColor).frame(height: 1)
                            HStack {
                                Text("Total")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(theme.grey2Color)
                                Spacer()
                                Text(ByteFormatters.mbps(downVal + upVal))
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(theme.fgColor)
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
                    store.chartHoverX[chartID] = location.x
                case .ended:
                    store.chartHoverX.removeValue(forKey: chartID)
                }
            }
        }
    }
}

// MARK: - Process Inspector Sparkline

public struct ProcessSparklineView: View {
    @Bindable var store: CommandCenterStore
    let chartID: String
    let values: [Double]
    let color: Color
    let theme: DotfilesThemePalette

    public init(
        store: CommandCenterStore,
        chartID: String,
        values: [Double],
        color: Color,
        theme: DotfilesThemePalette
    ) {
        self.store = store
        self.chartID = chartID
        self.values = values
        self.color = color
        self.theme = theme
    }

    public var body: some View {
        let series = values.isEmpty ? [0.0, 0.0] : values
        let maxVal = max(20.0, (series.max() ?? 0) * 1.18)
        let padL: CGFloat = 4
        let padR: CGFloat = 4
        let padT: CGFloat = 6
        let padB: CGFloat = 6

        GeometryReader { geo in
            let plotW = max(1, geo.size.width - padL - padR)
            let plotH = max(1, geo.size.height - padT - padB)
            let hoverIdx = snappedIndex(
                hoverX: store.chartHoverX[chartID],
                padL: padL,
                plotW: plotW,
                count: series.count
            )

            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    drawPlotBackdrop(ctx: &ctx, rect: CGRect(x: 0, y: 0, width: geo.size.width, height: geo.size.height), theme: theme)

                    // Midline subtle guide
                    let midY = padT + plotH * 0.5
                    var mid = Path()
                    mid.move(to: CGPoint(x: padL, y: midY))
                    mid.addLine(to: CGPoint(x: padL + plotW, y: midY))
                    ctx.stroke(mid, with: .color(theme.bg3Color.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

                    drawSmoothSeries(
                        ctx: &ctx,
                        values: series,
                        maxVal: maxVal,
                        padL: padL,
                        padT: padT,
                        plotW: plotW,
                        plotH: plotH,
                        color: color,
                        showEndpoint: hoverIdx == nil,
                        theme: theme
                    )

                    if let idx = hoverIdx, series.count >= 2 {
                        let snapX = padL + plotW * (CGFloat(idx) / CGFloat(series.count - 1))
                        drawCrosshair(ctx: &ctx, x: snapX, padT: padT, plotH: plotH, theme: theme)
                        let y = valueY(series[idx], maxVal: maxVal, padT: padT, plotH: plotH)
                        drawSnapDot(ctx: &ctx, at: CGPoint(x: snapX, y: y), color: color, theme: theme)
                    }
                }

                if let idx = hoverIdx, series.count >= 2 {
                    let snapX = padL + plotW * (CGFloat(idx) / CGFloat(series.count - 1))
                    let secondsAgo = max(0, (series.count - 1) - idx)
                    let timeLabel = secondsAgo == 0 ? "Now" : "-\(secondsAgo)s"
                    let val = series[idx]
                    let tooltipWidth: CGFloat = 104
                    let posX = tooltipX(snapX: snapX, tooltipWidth: tooltipWidth, containerWidth: geo.size.width, padL: 0)

                    HStack(spacing: 5) {
                        Text(timeLabel)
                            .foregroundStyle(theme.grey2Color)
                        Text(String(format: "%.1f%%", val))
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.fgColor)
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
                    store.chartHoverX[chartID] = location.x
                case .ended:
                    store.chartHoverX.removeValue(forKey: chartID)
                }
            }
        }
    }
}

// MARK: - Shared Rendering & Geometry Helpers

private func tooltipRow(dot: Color, label: String, value: String, theme: DotfilesThemePalette) -> some View {
    HStack(spacing: 5) {
        Circle()
            .fill(dot)
            .frame(width: 6, height: 6)
        Text(label)
            .font(.system(size: 10.5))
            .foregroundStyle(theme.grey2Color)
        Spacer(minLength: 4)
        Text(value)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(theme.fgColor)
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

private func drawXAxis(ctx: inout GraphicsContext, padL: CGFloat, plotW: CGFloat, bottomY: CGFloat, color: Color) {
    let xTicks: [(Double, String, UnitPoint)] = [
        (0.0, "-60s", .topLeading),
        (0.33, "-40s", .top),
        (0.66, "-20s", .top),
        (1.0, "Now", .topTrailing)
    ]
    for (frac, label, anchor) in xTicks {
        let x = padL + plotW * CGFloat(frac)
        let text = Text(label)
            .font(.system(size: 10.5, design: .monospaced))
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
        .init(color: color.opacity(theme.isDark ? 0.28 : 0.22), location: 0.0),
        .init(color: color.opacity(theme.isDark ? 0.08 : 0.06), location: 0.65),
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
        with: .color(color.opacity(theme.isDark ? 0.18 : 0.12)),
        style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
    )
    ctx.stroke(
        strokePath,
        with: .color(color),
        style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
    )

    if showEndpoint {
        drawSnapDot(ctx: &ctx, at: lastPoint, color: color, theme: theme)
    }
}
