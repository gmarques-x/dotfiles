import AppKit
import CoreGraphics
import Foundation

public enum MenuBarIconRenderer {
    /// Renders a crisp 18×18pt CoreGraphics template vector mark: a clean rounded
    /// square enclosing a 2×2 window-snap / command grid for Light and Dark menu bars.
    @MainActor
    public static func makeStatusBarImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            drawVectorMark(in: ctx, rect: rect)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawVectorMark(in ctx: CGContext, rect: CGRect) {
        let frameInset: CGFloat = 1.5
        let frameRect = rect.insetBy(dx: frameInset, dy: frameInset)
        let frameRadius: CGFloat = 3.25

        let outerPath = CGPath(
            roundedRect: frameRect,
            cornerWidth: frameRadius,
            cornerHeight: frameRadius,
            transform: nil
        )

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(outerPath)
        ctx.strokePath()

        // 2x2 window-snap / command grid centered inside the rounded square
        let tileSize: CGFloat = 4.0
        let tileGap: CGFloat = 1.5
        let gridSpan = tileSize * 2.0 + tileGap
        let originX = rect.midX - gridSpan * 0.5
        let originY = rect.midY - gridSpan * 0.5
        let tileRadius: CGFloat = 1.0

        ctx.setFillColor(NSColor.black.cgColor)
        for row in 0..<2 {
            for col in 0..<2 {
                let tileRect = CGRect(
                    x: originX + CGFloat(col) * (tileSize + tileGap),
                    y: originY + CGFloat(row) * (tileSize + tileGap),
                    width: tileSize,
                    height: tileSize
                )
                let tilePath = CGPath(
                    roundedRect: tileRect,
                    cornerWidth: tileRadius,
                    cornerHeight: tileRadius,
                    transform: nil
                )
                ctx.addPath(tilePath)
                ctx.fillPath()
            }
        }
        ctx.restoreGState()
    }
}
