import AppKit
import CoreGraphics
import Foundation
import VPNCore

/// Renders crisp 18×18pt system template menu bar icons for VPN reflecting connection state.
public enum VPNMenuBarIconRenderer {
    @MainActor
    public static func makeStatusBarImage(for state: VPNConnectionState) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            switch state {
            case .connected:
                drawShield(in: ctx, rect: rect, filled: true, transitioning: false, isError: false)
            case .connecting, .disconnecting:
                drawShield(in: ctx, rect: rect, filled: false, transitioning: true, isError: false)
            case .error:
                drawShield(in: ctx, rect: rect, filled: false, transitioning: false, isError: true)
            case .disconnected:
                drawShield(in: ctx, rect: rect, filled: false, transitioning: false, isError: false)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawShield(
        in ctx: CGContext,
        rect: CGRect,
        filled: Bool,
        transitioning: Bool,
        isError: Bool
    ) {
        let shieldRect = CGRect(x: 2.8, y: 2.0, width: 12.4, height: 14.0)
        let path = CGMutablePath()
        let midX = shieldRect.midX
        let topY = shieldRect.maxY
        let shoulderY = shieldRect.minY + shieldRect.height * 0.78
        let waistY = shieldRect.minY + shieldRect.height * 0.40
        let bottomY = shieldRect.minY

        path.move(to: CGPoint(x: midX, y: topY))
        path.addLine(to: CGPoint(x: shieldRect.maxX, y: shoulderY))
        path.addCurve(
            to: CGPoint(x: midX, y: bottomY),
            control1: CGPoint(x: shieldRect.maxX, y: waistY),
            control2: CGPoint(x: midX + shieldRect.width * 0.25, y: bottomY + shieldRect.height * 0.14)
        )
        path.addCurve(
            to: CGPoint(x: shieldRect.minX, y: shoulderY),
            control1: CGPoint(x: midX - shieldRect.width * 0.25, y: bottomY + shieldRect.height * 0.14),
            control2: CGPoint(x: shieldRect.minX, y: waistY)
        )
        path.closeSubpath()

        let ink = NSColor.black.cgColor

        ctx.saveGState()
        ctx.setShouldAntialias(true)

        if filled {
            ctx.addPath(path)
            ctx.setFillColor(ink)
            ctx.fillPath()

            // Crisp keyhole cutout inside filled shield for connected state
            ctx.setBlendMode(.clear)
            let dotR: CGFloat = 1.65
            let dotCenter = CGPoint(x: midX, y: shieldRect.midY + 0.9)
            ctx.fillEllipse(in: CGRect(
                x: dotCenter.x - dotR,
                y: dotCenter.y - dotR,
                width: dotR * 2,
                height: dotR * 2
            ))
            let stem = CGRect(x: midX - 0.85, y: dotCenter.y - 3.8, width: 1.7, height: 2.7)
            ctx.addPath(CGPath(roundedRect: stem, cornerWidth: 0.7, cornerHeight: 0.7, transform: nil))
            ctx.fillPath()
        } else {
            ctx.addPath(path)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.35)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.strokePath()

            ctx.setFillColor(ink)
            if transitioning {
                // Three small horizontal dots for connecting/disconnecting
                for dx in [-2.4, 0.0, 2.4] as [CGFloat] {
                    ctx.fillEllipse(in: CGRect(x: midX + dx - 0.85, y: shieldRect.midY - 0.4, width: 1.7, height: 1.7))
                }
            } else if isError {
                // Exclamation mark inside shield
                let bar = CGRect(x: midX - 0.75, y: shieldRect.midY - 0.6, width: 1.5, height: 4.0)
                ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 0.7, cornerHeight: 0.7, transform: nil))
                ctx.fillPath()
                ctx.fillEllipse(in: CGRect(x: midX - 0.85, y: shieldRect.midY - 3.0, width: 1.7, height: 1.7))
            } else {
                // Subtle center dot for idle disconnected state
                let dotR: CGFloat = 1.35
                ctx.fillEllipse(in: CGRect(
                    x: midX - dotR,
                    y: shieldRect.midY + 0.3 - dotR,
                    width: dotR * 2,
                    height: dotR * 2
                ))
            }
        }

        ctx.restoreGState()
    }
}
