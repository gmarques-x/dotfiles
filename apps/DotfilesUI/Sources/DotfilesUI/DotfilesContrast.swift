import AppKit
import Foundation
import SwiftUI

/// Linearized sRGB color value for deterministic WCAG 2.1 luminance & contrast math.
public struct SRGBColor: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public static let black = SRGBColor(r: 0, g: 0, b: 0)
    public static let white = SRGBColor(r: 1, g: 1, b: 1)

    public init(r: Double, g: Double, b: Double) {
        self.r = Self.clamp01(r)
        self.g = Self.clamp01(g)
        self.b = Self.clamp01(b)
    }

    public init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return nil
        }
        self.r = Double((value >> 16) & 0xFF) / 255.0
        self.g = Double((value >> 8) & 0xFF) / 255.0
        self.b = Double(value & 0xFF) / 255.0
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    /// WCAG 2.1 relative luminance using sRGB linearization threshold `0.04045`.
    public var relativeLuminance: Double {
        0.2126 * Self.linearize(r) + 0.7152 * Self.linearize(g) + 0.0722 * Self.linearize(b)
    }

    /// WCAG 2.1 contrast ratio in `[1.0, 21.0]`.
    public func contrastRatio(against other: SRGBColor) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Linear interpolation in sRGB space toward `other` by `fraction` in `[0, 1]`.
    public func blended(toward other: SRGBColor, fraction: Double) -> SRGBColor {
        let t = Self.clamp01(fraction)
        return SRGBColor(
            r: r + (other.r - r) * t,
            g: g + (other.g - g) * t,
            b: b + (other.b - b) * t
        )
    }

    /// Alpha-composites `self` over `background` in sRGB space.
    public func composited(over background: SRGBColor, alpha: Double) -> SRGBColor {
        let a = Self.clamp01(alpha)
        return SRGBColor(
            r: r * a + background.r * (1.0 - a),
            g: g * a + background.g * (1.0 - a),
            b: b * a + background.b * (1.0 - a)
        )
    }

    private static func linearize(_ channel: Double) -> Double {
        let c = clamp01(channel)
        if c <= 0.04045 {
            return c / 12.92
        }
        return pow((c + 0.055) / 1.055, 2.4)
    }

    private static func clamp01(_ value: Double) -> Double {
        min(max(value, 0.0), 1.0)
    }
}

/// Pure WCAG 2.1 contrast adjustment helpers.
public enum DotfilesContrast {
    /// Returns `color` unchanged if it already meets `minRatio` on every surface in `surfaces`;
    /// otherwise binary-searches the minimum blend toward `targetInk` (with pure white/black fallback)
    /// that achieves `minRatio` across all surfaces.
    public static func ensureMinContrast(
        _ color: SRGBColor,
        against surfaces: [SRGBColor],
        blendingToward targetInk: SRGBColor,
        minRatio: Double = 4.5
    ) -> SRGBColor {
        guard !surfaces.isEmpty else { return color }
        if minContrast(of: color, against: surfaces) >= minRatio {
            return color
        }

        if minContrast(of: targetInk, against: surfaces) >= minRatio {
            return binarySearchBlend(from: color, toward: targetInk, surfaces: surfaces, minRatio: minRatio)
        }

        let whiteMin = minContrast(of: .white, against: surfaces)
        let blackMin = minContrast(of: .black, against: surfaces)
        let fallbackInk: SRGBColor = whiteMin >= blackMin ? .white : .black

        if minContrast(of: fallbackInk, against: surfaces) >= minRatio {
            return binarySearchBlend(from: color, toward: fallbackInk, surfaces: surfaces, minRatio: minRatio)
        }

        return fallbackInk
    }

    /// Selects `preferredDarkInk` when provided and meeting `minRatio` on `fill`,
    /// otherwise picks pure white or pure black whichever maximizes contrast on `fill`.
    public static func bestInk(
        on fill: SRGBColor,
        preferredDarkInk: SRGBColor?,
        minRatio: Double = 4.5
    ) -> SRGBColor {
        if let preferredDarkInk, preferredDarkInk.contrastRatio(against: fill) >= minRatio {
            return preferredDarkInk
        }
        let whiteContrast = SRGBColor.white.contrastRatio(against: fill)
        let blackContrast = SRGBColor.black.contrastRatio(against: fill)
        return whiteContrast >= blackContrast ? .white : .black
    }

    public static func minContrast(of color: SRGBColor, against surfaces: [SRGBColor]) -> Double {
        surfaces.map { color.contrastRatio(against: $0) }.min() ?? 21.0
    }

    private static func binarySearchBlend(
        from start: SRGBColor,
        toward target: SRGBColor,
        surfaces: [SRGBColor],
        minRatio: Double
    ) -> SRGBColor {
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<36 {
            let mid = (lo + hi) * 0.5
            let candidate = start.blended(toward: target, fraction: mid)
            if minContrast(of: candidate, against: surfaces) >= minRatio {
                hi = mid
            } else {
                lo = mid
            }
        }
        return start.blended(toward: target, fraction: hi)
    }
}
