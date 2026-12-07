import AppKit
import CoreGraphics
import SwiftUI

enum SemaphorePalette {
    struct Swatch {
        let coreNS: NSColor
        let highlightNS: NSColor
        let glowNS: NSColor
        let swiftUI: Color
    }

    static func swatch(for color: SemaphoreColor) -> Swatch {
        switch color {
        case .green:
            return Swatch(
                coreNS: NSColor(srgbRed: 0.22, green: 0.94, blue: 0.56, alpha: 1.0),
                highlightNS: NSColor(srgbRed: 0.62, green: 1.0, blue: 0.78, alpha: 1.0),
                glowNS: NSColor(srgbRed: 0.14, green: 0.92, blue: 0.48, alpha: 1.0),
                swiftUI: Color(red: 0.22, green: 0.94, blue: 0.56)
            )
        case .yellow:
            return Swatch(
                coreNS: NSColor(srgbRed: 1.0, green: 0.84, blue: 0.08, alpha: 1.0),
                highlightNS: NSColor(srgbRed: 1.0, green: 0.95, blue: 0.56, alpha: 1.0),
                glowNS: NSColor(srgbRed: 1.0, green: 0.74, blue: 0.0, alpha: 1.0),
                swiftUI: Color(red: 1.0, green: 0.82, blue: 0.08)
            )
        case .red:
            return Swatch(
                coreNS: NSColor(srgbRed: 1.0, green: 0.27, blue: 0.24, alpha: 1.0),
                highlightNS: NSColor(srgbRed: 1.0, green: 0.62, blue: 0.58, alpha: 1.0),
                glowNS: NSColor(srgbRed: 1.0, green: 0.18, blue: 0.16, alpha: 1.0),
                swiftUI: Color(red: 1.0, green: 0.27, blue: 0.24)
            )
        case .blue:
            return Swatch(
                coreNS: NSColor(srgbRed: 0.18, green: 0.68, blue: 1.0, alpha: 1.0),
                highlightNS: NSColor(srgbRed: 0.62, green: 0.88, blue: 1.0, alpha: 1.0),
                glowNS: NSColor(srgbRed: 0.06, green: 0.54, blue: 1.0, alpha: 1.0),
                swiftUI: Color(red: 0.18, green: 0.68, blue: 1.0)
            )
        case .gray:
            return Swatch(
                coreNS: NSColor(srgbRed: 0.60, green: 0.62, blue: 0.65, alpha: 1.0),
                highlightNS: NSColor(srgbRed: 0.80, green: 0.82, blue: 0.85, alpha: 1.0),
                glowNS: NSColor(srgbRed: 0.56, green: 0.58, blue: 0.62, alpha: 0.65),
                swiftUI: Color(red: 0.60, green: 0.62, blue: 0.65)
            )
        }
    }
}

enum SemaphoreIcon {
    /// Renders a Retina-crisp non-template glowing LED semaphore dot for the macOS menu bar.
    static func menuBarImage(color: SemaphoreColor, pulsing: Bool = false) -> NSImage {
        let size = NSSize(width: 22, height: 22)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let swatch = SemaphorePalette.swatch(for: color)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            // 1. Soft radial bloom halo (matches luminous LED indicator in menu bar)
            let haloAlpha: CGFloat = (color == .gray) ? 0.35 : (pulsing ? 0.88 : 0.72)
            let haloColors = [
                swatch.glowNS.withAlphaComponent(haloAlpha).cgColor,
                swatch.glowNS.withAlphaComponent(haloAlpha * 0.42).cgColor,
                swatch.glowNS.withAlphaComponent(haloAlpha * 0.12).cgColor,
                swatch.glowNS.withAlphaComponent(0.0).cgColor,
            ] as CFArray
            let haloLocations: [CGFloat] = [0.0, 0.42, 0.72, 1.0]
            if let haloGradient = CGGradient(colorsSpace: colorSpace, colors: haloColors, locations: haloLocations) {
                ctx.drawRadialGradient(
                    haloGradient,
                    startCenter: center,
                    startRadius: 2.5,
                    endCenter: center,
                    endRadius: 10.5,
                    options: []
                )
            }

            // 2. Luminous orb core with subtle specular sheen
            let coreRadius: CGFloat = 4.3
            let coreRect = CGRect(
                x: center.x - coreRadius,
                y: center.y - coreRadius,
                width: coreRadius * 2,
                height: coreRadius * 2
            )
            ctx.saveGState()
            ctx.addEllipse(in: coreRect)
            ctx.clip()

            let coreColors = [
                swatch.highlightNS.cgColor,
                swatch.coreNS.cgColor,
                swatch.glowNS.cgColor,
            ] as CFArray
            let coreLocations: [CGFloat] = [0.0, 0.58, 1.0]
            if let coreGradient = CGGradient(colorsSpace: colorSpace, colors: coreColors, locations: coreLocations) {
                let highlightCenter = CGPoint(x: center.x - 1.1, y: center.y + 1.2)
                ctx.drawRadialGradient(
                    coreGradient,
                    startCenter: highlightCenter,
                    startRadius: 0.3,
                    endCenter: center,
                    endRadius: coreRadius * 1.15,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            ctx.restoreGState()

            // 3. Subtle crisp rim for legibility on both light and dark menu bars
            ctx.setStrokeColor(swatch.highlightNS.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(0.6)
            ctx.strokeEllipse(in: coreRect.insetBy(dx: 0.3, dy: 0.3))

            // 4. Optional subtle syncing halo ring while syncing/checking
            if pulsing {
                ctx.setStrokeColor(swatch.highlightNS.withAlphaComponent(0.75).cgColor)
                ctx.setLineWidth(1.1)
                let ringRadius: CGFloat = 7.4
                let ringRect = CGRect(
                    x: center.x - ringRadius,
                    y: center.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                )
                ctx.strokeEllipse(in: ringRect)
            }

            return true
        }
        image.isTemplate = false
        return image
    }
}
