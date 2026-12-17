import CoreConfig
import SwiftUI

/// Crisp miniature vector preview illustrating the snap zone, incremental resize, or
/// desktop/display behavior of a `WindowAction` using native macOS system colors.
public struct SnapGlyphView: View {
    public let action: WindowAction
    @Environment(\.dotfilesTheme) private var theme

    public init(action: WindowAction) {
        self.action = action
    }

    public var body: some View {
        ZStack {
            if let unitRect = normalizedZoneRect(for: action) {
                zonePreview(unitRect: unitRect)
            } else {
                specialPreview(for: action)
            }
        }
        .frame(width: 28, height: 20)
        .accessibilityHidden(true)
    }

    private var bezelFill: Color {
        Color(nsColor: .quaternaryLabelColor).opacity(0.28)
    }

    private var bezelStroke: Color {
        Color.secondary.opacity(0.45)
    }

    private var zoneFill: Color {
        theme.accentColor.opacity(0.28)
    }

    private var zoneStroke: Color {
        theme.accentColor
    }

    private func zonePreview(unitRect: CGRect) -> some View {
        Canvas { context, size in
            let outer = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            let outerPath = Path(roundedRect: outer, cornerRadius: 3.5)
            context.fill(outerPath, with: .color(bezelFill))
            context.stroke(outerPath, with: .color(bezelStroke), lineWidth: 1)

            let inner = outer.insetBy(dx: 2.0, dy: 2.0)
            let zone = CGRect(
                x: inner.minX + unitRect.minX * inner.width,
                y: inner.minY + unitRect.minY * inner.height,
                width: max(3, unitRect.width * inner.width),
                height: max(3, unitRect.height * inner.height)
            )
            let zonePath = Path(roundedRect: zone, cornerRadius: 1.75)
            context.fill(zonePath, with: .color(zoneFill))
            context.stroke(zonePath, with: .color(zoneStroke), lineWidth: 1)
        }
    }

    /// Vector expanding (`makeLarger`) and contracting (`makeSmaller`) corner-arrow glyphs.
    private func incrementalResizeGlyph(expanding: Bool) -> some View {
        Canvas { context, size in
            let outer = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            let outerPath = Path(roundedRect: outer, cornerRadius: 3.5)
            context.fill(outerPath, with: .color(bezelFill))
            context.stroke(outerPath, with: .color(bezelStroke), lineWidth: 1)

            let boxInsetX: CGFloat = expanding ? 6.5 : 8.0
            let boxInsetY: CGFloat = expanding ? 5.0 : 5.8
            let innerBox = outer.insetBy(dx: boxInsetX, dy: boxInsetY)
            let boxPath = Path(roundedRect: innerBox, cornerRadius: 1.5)
            context.fill(boxPath, with: .color(zoneFill))
            context.stroke(boxPath, with: .color(zoneStroke.opacity(0.8)), lineWidth: 0.85)

            let corners: [(CGPoint, CGPoint)] = [
                (CGPoint(x: outer.minX + 3.2, y: outer.minY + 3.0), CGPoint(x: outer.minX + 7.2, y: outer.minY + 6.2)),
                (CGPoint(x: outer.maxX - 3.2, y: outer.minY + 3.0), CGPoint(x: outer.maxX - 7.2, y: outer.minY + 6.2)),
                (CGPoint(x: outer.minX + 3.2, y: outer.maxY - 3.0), CGPoint(x: outer.minX + 7.2, y: outer.maxY - 6.2)),
                (CGPoint(x: outer.maxX - 3.2, y: outer.maxY - 3.0), CGPoint(x: outer.maxX - 7.2, y: outer.maxY - 6.2))
            ]

            let arrowStyle = StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
            for (outerPt, innerPt) in corners {
                let tip = expanding ? outerPt : innerPt
                let tail = expanding ? innerPt : outerPt
                let dx: CGFloat = tip.x < tail.x ? 2.4 : -2.4
                let dy: CGFloat = tip.y < tail.y ? 2.1 : -2.1

                var shaft = Path()
                shaft.move(to: tail)
                shaft.addLine(to: tip)
                context.stroke(shaft, with: .color(zoneStroke), style: arrowStyle)

                var head = Path()
                head.move(to: CGPoint(x: tip.x + dx, y: tip.y))
                head.addLine(to: tip)
                head.addLine(to: CGPoint(x: tip.x, y: tip.y + dy))
                context.stroke(head, with: .color(zoneStroke), style: arrowStyle)
            }
        }
    }

    @ViewBuilder
    private func specialPreview(for action: WindowAction) -> some View {
        switch action {
        case .makeLarger:
            incrementalResizeGlyph(expanding: true)

        case .makeSmaller:
            incrementalResizeGlyph(expanding: false)

        case .restore:
            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(bezelFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(bezelStroke, lineWidth: 1)
                    )
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(zoneStroke)
            }

        case .previousDisplay, .nextDisplay:
            displayGlyph(isNext: action == .nextDisplay)

        case .previousDesktop, .nextDesktop:
            desktopMoveWindowGlyph(isNext: action == .nextDesktop)

        default:
            EmptyView()
        }
    }

    private func displayGlyph(isNext: Bool) -> some View {
        HStack(spacing: 2) {
            miniMonitor(highlighted: !isNext)
            miniMonitor(highlighted: isNext)
        }
        .overlay(
            Image(systemName: isNext ? "arrow.right" : "arrow.left")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(.primary)
                .padding(1.5)
                .background(
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .overlay(Circle().strokeBorder(bezelStroke, lineWidth: 0.75))
                )
        )
    }

    private func miniMonitor(highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2.4, style: .continuous)
            .fill(highlighted ? zoneFill : bezelFill)
            .overlay(
                RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                    .strokeBorder(highlighted ? zoneStroke : bezelStroke, lineWidth: 1)
            )
            .frame(width: 12.5, height: 16)
    }

    private func desktopMoveWindowGlyph(isNext: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(bezelFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(bezelStroke, lineWidth: 1)
                )

            HStack(spacing: 2.5) {
                if !isNext {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(zoneStroke)
                }
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(zoneFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .strokeBorder(zoneStroke, lineWidth: 0.9)
                    )
                    .frame(width: 10, height: 11)
                if isNext {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(zoneStroke)
                }
            }
        }
    }

    private func normalizedZoneRect(for action: WindowAction) -> CGRect? {
        switch action {
        case .leftHalf:
            return CGRect(x: 0.0, y: 0.0, width: 0.5, height: 1.0)
        case .rightHalf:
            return CGRect(x: 0.5, y: 0.0, width: 0.5, height: 1.0)
        case .topHalf:
            return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 0.5)
        case .bottomHalf:
            return CGRect(x: 0.0, y: 0.5, width: 1.0, height: 0.5)

        case .topLeft:
            return CGRect(x: 0.0, y: 0.0, width: 0.5, height: 0.5)
        case .topRight:
            return CGRect(x: 0.5, y: 0.0, width: 0.5, height: 0.5)
        case .bottomLeft:
            return CGRect(x: 0.0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight:
            return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)

        case .leftThird:
            return CGRect(x: 0.0, y: 0.0, width: 1.0 / 3.0, height: 1.0)
        case .centerThird:
            return CGRect(x: 1.0 / 3.0, y: 0.0, width: 1.0 / 3.0, height: 1.0)
        case .rightThird:
            return CGRect(x: 2.0 / 3.0, y: 0.0, width: 1.0 / 3.0, height: 1.0)
        case .firstTwoThirds:
            return CGRect(x: 0.0, y: 0.0, width: 2.0 / 3.0, height: 1.0)
        case .lastTwoThirds:
            return CGRect(x: 1.0 / 3.0, y: 0.0, width: 2.0 / 3.0, height: 1.0)

        case .maximize:
            return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        case .almostMaximize:
            return CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        case .center:
            return CGRect(x: 0.2, y: 0.18, width: 0.6, height: 0.64)

        default:
            return nil
        }
    }
}
