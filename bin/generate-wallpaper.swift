import AppKit
import CoreGraphics
import CoreText
import Foundation

// Native CoreGraphics/CoreText 5K Focal Specimen Argon periodic-table wallpaper renderer.
// Usage: generate-wallpaper <palettes.json> <theme-id> <output.png> [--width 3024] [--height 1964]

struct PaletteManifest: Decodable {
    let themes: [ThemeEntry]
}

struct ThemeEntry: Decodable {
    let id: String
    let name: String
    let mode: String
    let accent: String
    let bg_dim: String
    let bg: String
    let bg1: String
    let bg2: String
    let bg3: String
    let fg: String
    let grey: String
    let grey2: String
    let red: String
    let orange: String
    let yellow: String
    let green: String
    let aqua: String
    let blue: String
    let purple: String

    var accentHex: String {
        switch accent {
        case "red": return red
        case "orange": return orange
        case "yellow": return yellow
        case "green": return green
        case "aqua": return aqua
        case "blue": return blue
        case "purple": return purple
        default: return blue
        }
    }
}

struct RGB {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        self.r = CGFloat((value >> 16) & 0xFF) / 255.0
        self.g = CGFloat((value >> 8) & 0xFF) / 255.0
        self.b = CGFloat(value & 0xFF) / 255.0
    }

    init(r: CGFloat, g: CGFloat, b: CGFloat) {
        self.r = r
        self.g = g
        self.b = b
    }

    func cgColor(alpha: CGFloat = 1.0) -> CGColor {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, alpha])!
    }

    func nsColor(alpha: CGFloat = 1.0) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    func blended(toward other: RGB, amount t: CGFloat) -> RGB {
        let clamped = max(0, min(1, t))
        return RGB(
            r: r + (other.r - r) * clamped,
            g: g + (other.g - g) * clamped,
            b: b + (other.b - b) * clamped
        )
    }

    var relativeLuminance: CGFloat {
        func linear(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrastRatio(against other: RGB) -> CGFloat {
        let l1 = max(relativeLuminance, other.relativeLuminance)
        let l2 = min(relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    func lifted(toward target: RGB, against bg: RGB, minContrast: CGFloat) -> RGB {
        if contrastRatio(against: bg) >= minContrast {
            return self
        }
        var lo: CGFloat = 0
        var hi: CGFloat = 1
        for _ in 0..<18 {
            let mid = (lo + hi) * 0.5
            if blended(toward: target, amount: mid).contrastRatio(against: bg) >= minContrast {
                hi = mid
            } else {
                lo = mid
            }
        }
        return blended(toward: target, amount: hi)
    }
}

struct ElementSpec {
    let number: Int
    let symbol: String
    let col: Int // 1..18
    let row: Int // 1..7 main, 8 lanthanides, 9 actinides
}

// Complete 118-element IUPAC periodic table (Periods 1-7 + Lanthanides 57-71 + Actinides 89-103)
let periodicElements: [ElementSpec] = [
    // Period 1
    ElementSpec(number: 1, symbol: "H", col: 1, row: 1),
    ElementSpec(number: 2, symbol: "He", col: 18, row: 1),
    // Period 2
    ElementSpec(number: 3, symbol: "Li", col: 1, row: 2),
    ElementSpec(number: 4, symbol: "Be", col: 2, row: 2),
    ElementSpec(number: 5, symbol: "B", col: 13, row: 2),
    ElementSpec(number: 6, symbol: "C", col: 14, row: 2),
    ElementSpec(number: 7, symbol: "N", col: 15, row: 2),
    ElementSpec(number: 8, symbol: "O", col: 16, row: 2),
    ElementSpec(number: 9, symbol: "F", col: 17, row: 2),
    ElementSpec(number: 10, symbol: "Ne", col: 18, row: 2),
    // Period 3
    ElementSpec(number: 11, symbol: "Na", col: 1, row: 3),
    ElementSpec(number: 12, symbol: "Mg", col: 2, row: 3),
    ElementSpec(number: 13, symbol: "Al", col: 13, row: 3),
    ElementSpec(number: 14, symbol: "Si", col: 14, row: 3),
    ElementSpec(number: 15, symbol: "P", col: 15, row: 3),
    ElementSpec(number: 16, symbol: "S", col: 16, row: 3),
    ElementSpec(number: 17, symbol: "Cl", col: 17, row: 3),
    ElementSpec(number: 18, symbol: "Ar", col: 18, row: 3),
    // Period 4
    ElementSpec(number: 19, symbol: "K", col: 1, row: 4),
    ElementSpec(number: 20, symbol: "Ca", col: 2, row: 4),
    ElementSpec(number: 21, symbol: "Sc", col: 3, row: 4),
    ElementSpec(number: 22, symbol: "Ti", col: 4, row: 4),
    ElementSpec(number: 23, symbol: "V", col: 5, row: 4),
    ElementSpec(number: 24, symbol: "Cr", col: 6, row: 4),
    ElementSpec(number: 25, symbol: "Mn", col: 7, row: 4),
    ElementSpec(number: 26, symbol: "Fe", col: 8, row: 4),
    ElementSpec(number: 27, symbol: "Co", col: 9, row: 4),
    ElementSpec(number: 28, symbol: "Ni", col: 10, row: 4),
    ElementSpec(number: 29, symbol: "Cu", col: 11, row: 4),
    ElementSpec(number: 30, symbol: "Zn", col: 12, row: 4),
    ElementSpec(number: 31, symbol: "Ga", col: 13, row: 4),
    ElementSpec(number: 32, symbol: "Ge", col: 14, row: 4),
    ElementSpec(number: 33, symbol: "As", col: 15, row: 4),
    ElementSpec(number: 34, symbol: "Se", col: 16, row: 4),
    ElementSpec(number: 35, symbol: "Br", col: 17, row: 4),
    ElementSpec(number: 36, symbol: "Kr", col: 18, row: 4),
    // Period 5
    ElementSpec(number: 37, symbol: "Rb", col: 1, row: 5),
    ElementSpec(number: 38, symbol: "Sr", col: 2, row: 5),
    ElementSpec(number: 39, symbol: "Y", col: 3, row: 5),
    ElementSpec(number: 40, symbol: "Zr", col: 4, row: 5),
    ElementSpec(number: 41, symbol: "Nb", col: 5, row: 5),
    ElementSpec(number: 42, symbol: "Mo", col: 6, row: 5),
    ElementSpec(number: 43, symbol: "Tc", col: 7, row: 5),
    ElementSpec(number: 44, symbol: "Ru", col: 8, row: 5),
    ElementSpec(number: 45, symbol: "Rh", col: 9, row: 5),
    ElementSpec(number: 46, symbol: "Pd", col: 10, row: 5),
    ElementSpec(number: 47, symbol: "Ag", col: 11, row: 5),
    ElementSpec(number: 48, symbol: "Cd", col: 12, row: 5),
    ElementSpec(number: 49, symbol: "In", col: 13, row: 5),
    ElementSpec(number: 50, symbol: "Sn", col: 14, row: 5),
    ElementSpec(number: 51, symbol: "Sb", col: 15, row: 5),
    ElementSpec(number: 52, symbol: "Te", col: 16, row: 5),
    ElementSpec(number: 53, symbol: "I", col: 17, row: 5),
    ElementSpec(number: 54, symbol: "Xe", col: 18, row: 5),
    // Period 6 (main row; 57-71 in Lanthanide row)
    ElementSpec(number: 55, symbol: "Cs", col: 1, row: 6),
    ElementSpec(number: 56, symbol: "Ba", col: 2, row: 6),
    ElementSpec(number: 72, symbol: "Hf", col: 4, row: 6),
    ElementSpec(number: 73, symbol: "Ta", col: 5, row: 6),
    ElementSpec(number: 74, symbol: "W", col: 6, row: 6),
    ElementSpec(number: 75, symbol: "Re", col: 7, row: 6),
    ElementSpec(number: 76, symbol: "Os", col: 8, row: 6),
    ElementSpec(number: 77, symbol: "Ir", col: 9, row: 6),
    ElementSpec(number: 78, symbol: "Pt", col: 10, row: 6),
    ElementSpec(number: 79, symbol: "Au", col: 11, row: 6),
    ElementSpec(number: 80, symbol: "Hg", col: 12, row: 6),
    ElementSpec(number: 81, symbol: "Tl", col: 13, row: 6),
    ElementSpec(number: 82, symbol: "Pb", col: 14, row: 6),
    ElementSpec(number: 83, symbol: "Bi", col: 15, row: 6),
    ElementSpec(number: 84, symbol: "Po", col: 16, row: 6),
    ElementSpec(number: 85, symbol: "At", col: 17, row: 6),
    ElementSpec(number: 86, symbol: "Rn", col: 18, row: 6),
    // Period 7 (main row; 89-103 in Actinide row)
    ElementSpec(number: 87, symbol: "Fr", col: 1, row: 7),
    ElementSpec(number: 88, symbol: "Ra", col: 2, row: 7),
    ElementSpec(number: 104, symbol: "Rf", col: 4, row: 7),
    ElementSpec(number: 105, symbol: "Db", col: 5, row: 7),
    ElementSpec(number: 106, symbol: "Sg", col: 6, row: 7),
    ElementSpec(number: 107, symbol: "Bh", col: 7, row: 7),
    ElementSpec(number: 108, symbol: "Hs", col: 8, row: 7),
    ElementSpec(number: 109, symbol: "Mt", col: 9, row: 7),
    ElementSpec(number: 110, symbol: "Ds", col: 10, row: 7),
    ElementSpec(number: 111, symbol: "Rg", col: 11, row: 7),
    ElementSpec(number: 112, symbol: "Cn", col: 12, row: 7),
    ElementSpec(number: 113, symbol: "Nh", col: 13, row: 7),
    ElementSpec(number: 114, symbol: "Fl", col: 14, row: 7),
    ElementSpec(number: 115, symbol: "Mc", col: 15, row: 7),
    ElementSpec(number: 116, symbol: "Lv", col: 16, row: 7),
    ElementSpec(number: 117, symbol: "Ts", col: 17, row: 7),
    ElementSpec(number: 118, symbol: "Og", col: 18, row: 7),
    // Lanthanides (57-71)
    ElementSpec(number: 57, symbol: "La", col: 4, row: 8),
    ElementSpec(number: 58, symbol: "Ce", col: 5, row: 8),
    ElementSpec(number: 59, symbol: "Pr", col: 6, row: 8),
    ElementSpec(number: 60, symbol: "Nd", col: 7, row: 8),
    ElementSpec(number: 61, symbol: "Pm", col: 8, row: 8),
    ElementSpec(number: 62, symbol: "Sm", col: 9, row: 8),
    ElementSpec(number: 63, symbol: "Eu", col: 10, row: 8),
    ElementSpec(number: 64, symbol: "Gd", col: 11, row: 8),
    ElementSpec(number: 65, symbol: "Tb", col: 12, row: 8),
    ElementSpec(number: 66, symbol: "Dy", col: 13, row: 8),
    ElementSpec(number: 67, symbol: "Ho", col: 14, row: 8),
    ElementSpec(number: 68, symbol: "Er", col: 15, row: 8),
    ElementSpec(number: 69, symbol: "Tm", col: 16, row: 8),
    ElementSpec(number: 70, symbol: "Yb", col: 17, row: 8),
    ElementSpec(number: 71, symbol: "Lu", col: 18, row: 8),
    // Actinides (89-103)
    ElementSpec(number: 89, symbol: "Ac", col: 4, row: 9),
    ElementSpec(number: 90, symbol: "Th", col: 5, row: 9),
    ElementSpec(number: 91, symbol: "Pa", col: 6, row: 9),
    ElementSpec(number: 92, symbol: "U", col: 7, row: 9),
    ElementSpec(number: 93, symbol: "Np", col: 8, row: 9),
    ElementSpec(number: 94, symbol: "Pu", col: 9, row: 9),
    ElementSpec(number: 95, symbol: "Am", col: 10, row: 9),
    ElementSpec(number: 96, symbol: "Cm", col: 11, row: 9),
    ElementSpec(number: 97, symbol: "Bk", col: 12, row: 9),
    ElementSpec(number: 98, symbol: "Cf", col: 13, row: 9),
    ElementSpec(number: 99, symbol: "Es", col: 14, row: 9),
    ElementSpec(number: 100, symbol: "Fm", col: 15, row: 9),
    ElementSpec(number: 101, symbol: "Md", col: 16, row: 9),
    ElementSpec(number: 102, symbol: "No", col: 17, row: 9),
    ElementSpec(number: 103, symbol: "Lr", col: 18, row: 9),
]

func monoFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    let candidates: [String]
    switch weight {
    case .bold, .heavy:
        candidates = ["JetBrainsMono-Bold", "JetBrainsMonoNF-Bold", "JetBrainsMonoNL-Bold"]
    case .semibold:
        candidates = ["JetBrainsMono-SemiBold", "JetBrainsMonoNF-SemiBold", "JetBrainsMono-Bold"]
    case .medium:
        candidates = ["JetBrainsMono-Medium", "JetBrainsMonoNF-Medium", "JetBrainsMono-Regular"]
    default:
        candidates = ["JetBrainsMono-Regular", "JetBrainsMonoNF-Regular", "JetBrainsMonoNL-Regular"]
    }
    for name in candidates {
        if let f = NSFont(name: name, size: size) {
            return f
        }
    }
    return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
}

func uiFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    NSFont.systemFont(ofSize: size, weight: weight)
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawText(
    _ text: String,
    at point: CGPoint,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) {
    var attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    if kern != 0 {
        attrs[.kern] = kern
    }
    (text as NSString).draw(at: point, withAttributes: attrs)
}

func drawCenteredText(
    _ text: String,
    in rect: CGRect,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) {
    var attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    if kern != 0 {
        attrs[.kern] = kern
    }
    let size = (text as NSString).size(withAttributes: attrs)
    let x = rect.minX + (rect.width - size.width) * 0.5
    let y = rect.minY + (rect.height - size.height) * 0.5
    (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
}

func renderWallpaper(theme: ThemeEntry, width: Int, height: Int, outputURL: URL) throws {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let scale = min(w / 3024.0, h / 1964.0)
    let isDark = theme.mode == "dark"

    let bgDim = RGB(hex: theme.bg_dim)
    let bg = RGB(hex: theme.bg)
    let bg1 = RGB(hex: theme.bg1)
    let bg3 = RGB(hex: theme.bg3)
    let fg = RGB(hex: theme.fg)
    let grey2 = RGB(hex: theme.grey2)
    let aqua = RGB(hex: theme.aqua)
    let accent = RGB(hex: theme.accentHex)

    let inkTarget = isDark ? RGB(hex: "#f5f7fa") : RGB(hex: "#14171f")
    let primaryInk = fg.lifted(toward: inkTarget, against: bg1, minContrast: 5.5)
    let mutedInk = grey2.lifted(toward: primaryInk, against: bg1, minContrast: 4.5)
    let aquaInk = aqua.lifted(toward: primaryInk, against: bg1, minContrast: 4.2)
    let accentInk = accent.lifted(toward: primaryInk, against: bg1, minContrast: 4.2)

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: width,
              height: height,
              bitsPerComponent: 8,
              bytesPerRow: width * 4,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )
    else {
        throw NSError(domain: "ArWallpaper", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate CGContext"])
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)
    ctx.interpolationQuality = .high

    // Flip coordinate space to top-down (y = 0 at top)
    ctx.translateBy(x: 0, y: h)
    ctx.scaleBy(x: 1, y: -1)

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    defer { NSGraphicsContext.restoreGraphicsState() }

    // Layout geometry for 18-column IUPAC table + Lanthanides/Actinides
    let cellSize = 132.0 * scale
    let cellGap = 16.0 * scale
    let step = cellSize + cellGap
    let fBlockGap = 48.0 * scale

    let totalW = 18.0 * cellSize + 17.0 * cellGap
    let mainH = 7.0 * cellSize + 6.0 * cellGap
    let fBlockH = 2.0 * cellSize + cellGap
    let totalH = mainH + fBlockGap + fBlockH

    let originX = (w - totalW) * 0.5
    let originY = (h - totalH) * 0.5

    func cellRect(col: Int, row: Int) -> CGRect {
        let x = originX + CGFloat(col - 1) * step
        let y: CGFloat
        if row <= 7 {
            y = originY + CGFloat(row - 1) * step
        } else {
            y = originY + mainH + fBlockGap + CGFloat(row - 8) * step
        }
        return CGRect(x: x, y: y, width: cellSize, height: cellSize)
    }

    let arRect = cellRect(col: 18, row: 3)
    let arCenter = CGPoint(x: arRect.midX, y: arRect.midY)

    // Specimen card geometry nestled symmetrically inside the center valley (cols 3..12, rows 1..3)
    let valleyMinX = originX + 2.0 * step
    let valleyWidth = 10.0 * cellSize + 9.0 * cellGap
    let row3Bottom = originY + 2.0 * step + cellSize
    let cardH = 320.0 * scale
    let cardW = 940.0 * scale
    let cardX = valleyMinX + (valleyWidth - cardW) * 0.5
    let cardY = row3Bottom - cardH
    let cardRect = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)

    // ── Backdrop: diagonal bg_dim -> bg (55%) -> bg_dim linear gradient ──
    let linearColors = [bgDim.cgColor(), bg.cgColor(), bgDim.cgColor()] as CFArray
    let linearLocations: [CGFloat] = [0.0, 0.55, 1.0]
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: linearColors, locations: linearLocations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: w, y: h),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Soft radial atmospheric bloom centered on cell 18 Ar
    let bloomInnerAlpha: CGFloat = isDark ? 0.24 : 0.18
    let bloomMidAlpha: CGFloat = isDark ? 0.10 : 0.08
    let radialColors = [
        accent.cgColor(alpha: bloomInnerAlpha),
        aqua.cgColor(alpha: bloomMidAlpha),
        bg.cgColor(alpha: 0.0),
    ] as CFArray
    let radialLocations: [CGFloat] = [0.0, 0.45, 1.0]
    if let bloom = CGGradient(colorsSpace: colorSpace, colors: radialColors, locations: radialLocations) {
        ctx.drawRadialGradient(
            bloom,
            startCenter: arCenter,
            startRadius: 0,
            endCenter: arCenter,
            endRadius: 760.0 * scale,
            options: [.drawsAfterEndLocation]
        )
    }

    // ── Layer 1 (underneath): dashed accent leader line with terminal anchor dots ──
    let leaderY = arRect.midY
    let leaderStart = CGPoint(x: cardRect.maxX, y: leaderY)
    let leaderEnd = CGPoint(x: arRect.minX, y: leaderY)

    ctx.saveGState()
    ctx.setStrokeColor(accent.cgColor(alpha: 0.78))
    ctx.setLineWidth(2.6 * scale)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [10.0 * scale, 8.0 * scale])
    ctx.beginPath()
    ctx.move(to: leaderStart)
    ctx.addLine(to: leaderEnd)
    ctx.strokePath()
    ctx.restoreGState()

    // Terminal anchor dots
    let dotRadius = 5.5 * scale
    ctx.saveGState()
    ctx.setFillColor(accent.cgColor(alpha: 0.92))
    ctx.fillEllipse(in: CGRect(
        x: leaderStart.x - dotRadius, y: leaderStart.y - dotRadius,
        width: dotRadius * 2, height: dotRadius * 2
    ))
    ctx.fillEllipse(in: CGRect(
        x: leaderEnd.x - dotRadius, y: leaderEnd.y - dotRadius,
        width: dotRadius * 2, height: dotRadius * 2
    ))
    ctx.restoreGState()

    // ── Layer 2: 118-element IUPAC periodic table ──
    let tileRadius = 8.0 * scale
    let tileBorderW = 1.4 * scale
    let numFont = monoFont(size: 19.0 * scale, weight: .medium)
    let symFont = monoFont(size: 40.0 * scale, weight: .semibold)
    let arNumFont = monoFont(size: 20.0 * scale, weight: .semibold)
    let arSymFont = monoFont(size: 42.0 * scale, weight: .bold)
    let rangeFont = monoFont(size: 18.0 * scale, weight: .medium)

    // Subtle range markers in col 3 rows 6 & 7 pointing to Lanthanides/Actinides
    for (row, label) in [(6, "57–71"), (7, "89–103")] {
        let r = cellRect(col: 3, row: row)
        let path = roundedRectPath(r, radius: tileRadius)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(bg3.cgColor(alpha: 0.55))
        ctx.setLineWidth(1.2 * scale)
        ctx.setLineDash(phase: 0, lengths: [5.0 * scale, 5.0 * scale])
        ctx.strokePath()
        ctx.restoreGState()
        drawCenteredText(label, in: r, font: rangeFont, color: mutedInk.nsColor(alpha: 0.65))
    }

    // Draw all non-Ar elements first
    let tileBg1Alpha: CGFloat = isDark ? 0.78 : 0.84
    let tileBorderAlpha: CGFloat = isDark ? 0.88 : 0.92
    let tileNumColor = mutedInk.nsColor(alpha: isDark ? 0.82 : 0.85)
    let tileSymColor = primaryInk.nsColor(alpha: isDark ? 0.86 : 0.88)

    for el in periodicElements where el.number != 18 {
        let r = cellRect(col: el.col, row: el.row)
        let path = roundedRectPath(r, radius: tileRadius)

        // 1. Opaque bg base coat: cleanly occludes the dashed leader behind Al, Si, P, S, Cl
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(bg.cgColor(alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        // 2. Translucent bg1 surface tint + crisp bg3 hairline border
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(bg1.cgColor(alpha: tileBg1Alpha))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(bg3.cgColor(alpha: tileBorderAlpha))
        ctx.setLineWidth(tileBorderW)
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Atomic number (top-left) + symbol (centered)
        drawText(
            "\(el.number)",
            at: CGPoint(x: r.minX + 12.0 * scale, y: r.minY + 10.0 * scale),
            font: numFont,
            color: tileNumColor
        )
        let symBox = CGRect(x: r.minX, y: r.minY + 28.0 * scale, width: r.width, height: r.height - 32.0 * scale)
        drawCenteredText(el.symbol, in: symBox, font: symFont, color: tileSymColor)
    }

    // Draw focal element 18 Ar on top with outer accent halo
    let arPath = roundedRectPath(arRect, radius: tileRadius)
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 32.0 * scale,
        color: accent.cgColor(alpha: isDark ? 0.60 : 0.42)
    )
    ctx.addPath(arPath)
    ctx.setFillColor(bg1.cgColor(alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle accent wash inside cell 18 Ar + crisp 2.4pt (scaled) accent stroke
    ctx.saveGState()
    ctx.addPath(arPath)
    ctx.setFillColor(accent.cgColor(alpha: isDark ? 0.14 : 0.10))
    ctx.fillPath()
    ctx.addPath(arPath)
    ctx.setStrokeColor(accent.cgColor(alpha: 1.0))
    ctx.setLineWidth(3.0 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    drawText(
        "18",
        at: CGPoint(x: arRect.minX + 12.0 * scale, y: arRect.minY + 10.0 * scale),
        font: arNumFont,
        color: accentInk.nsColor(alpha: 1.0)
    )
    let arSymBox = CGRect(
        x: arRect.minX, y: arRect.minY + 28.0 * scale,
        width: arRect.width, height: arRect.height - 32.0 * scale
    )
    drawCenteredText("Ar", in: arSymBox, font: arSymFont, color: primaryInk.nsColor(alpha: 1.0))

    // Re-stamp right-side anchor dot cleanly on the cell 18 Ar border edge
    ctx.saveGState()
    ctx.setFillColor(accent.cgColor(alpha: 1.0))
    ctx.fillEllipse(in: CGRect(
        x: leaderEnd.x - dotRadius, y: leaderEnd.y - dotRadius,
        width: dotRadius * 2, height: dotRadius * 2
    ))
    ctx.restoreGState()

    // ── Layer 3: Enlarged Argon Specimen Card (Zen Frame) ──
    let cardRadius = 14.0 * scale
    let cardPath = roundedRectPath(cardRect, radius: cardRadius)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: 14.0 * scale),
        blur: 36.0 * scale,
        color: (isDark ? RGB(hex: "#000000") : bg3).cgColor(alpha: isDark ? 0.36 : 0.30)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(bg1.cgColor(alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(accent.cgColor(alpha: 0.95))
    ctx.setLineWidth(2.4 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    // Re-stamp left-side anchor dot cleanly on the specimen card right edge
    ctx.saveGState()
    ctx.setFillColor(accent.cgColor(alpha: 1.0))
    ctx.fillEllipse(in: CGRect(
        x: leaderStart.x - dotRadius, y: leaderStart.y - dotRadius,
        width: dotRadius * 2, height: dotRadius * 2
    ))
    ctx.restoreGState()

    // Inset framed 18 / Ar square inside specimen card
    let cardPad = 36.0 * scale
    let insetSize = cardRect.height - cardPad * 2.0
    let insetRect = CGRect(
        x: cardRect.minX + cardPad,
        y: cardRect.minY + cardPad,
        width: insetSize,
        height: insetSize
    )
    let insetPath = roundedRectPath(insetRect, radius: 11.0 * scale)

    ctx.saveGState()
    ctx.addPath(insetPath)
    ctx.setFillColor(bgDim.cgColor(alpha: 1.0))
    ctx.fillPath()
    ctx.addPath(insetPath)
    ctx.setStrokeColor(accent.cgColor(alpha: 0.90))
    ctx.setLineWidth(2.2 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    drawText(
        "18",
        at: CGPoint(x: insetRect.minX + 20.0 * scale, y: insetRect.minY + 18.0 * scale),
        font: monoFont(size: 30.0 * scale, weight: .semibold),
        color: accentInk.nsColor(alpha: 1.0)
    )
    let insetSymBox = CGRect(
        x: insetRect.minX,
        y: insetRect.minY + 46.0 * scale,
        width: insetRect.width,
        height: insetRect.height - 56.0 * scale
    )
    drawCenteredText(
        "Ar",
        in: insetSymBox,
        font: monoFont(size: 98.0 * scale, weight: .bold),
        color: primaryInk.nsColor(alpha: 1.0)
    )

    // Right typographic metadata stack (optically centered against inset square)
    let textX = insetRect.maxX + 44.0 * scale
    let eyebrowFont = monoFont(size: 22.0 * scale, weight: .semibold)
    let titleFont = uiFont(size: 64.0 * scale, weight: .semibold)
    let massFont = monoFont(size: 25.0 * scale, weight: .regular)
    let groupFont = monoFont(size: 23.0 * scale, weight: .medium)

    let line1Y = insetRect.minY + 22.0 * scale
    let line2Y = line1Y + 38.0 * scale
    let line3Y = line2Y + 86.0 * scale
    let line4Y = line3Y + 46.0 * scale

    drawText(
        "✦ ARGON · NOBLE GAS",
        at: CGPoint(x: textX, y: line1Y),
        font: eyebrowFont,
        color: accentInk.nsColor(alpha: 1.0),
        kern: 1.8 * scale
    )
    drawText(
        "Argon",
        at: CGPoint(x: textX, y: line2Y),
        font: titleFont,
        color: primaryInk.nsColor(alpha: 1.0)
    )
    drawText(
        "39.948 u · [Ne] 3s² 3p⁶",
        at: CGPoint(x: textX, y: line3Y),
        font: massFont,
        color: mutedInk.nsColor(alpha: 1.0)
    )
    drawText(
        "Group 18 · Period 3 · 2 · 8 · 8",
        at: CGPoint(x: textX, y: line4Y),
        font: groupFont,
        color: aquaInk.nsColor(alpha: 1.0)
    )

    // Write PNG atomically
    guard let image = ctx.makeImage() else {
        throw NSError(domain: "ArWallpaper", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage"])
    }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: width, height: height)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ArWallpaper", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try FileManager.default.createDirectory(
        at: outputURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try pngData.write(to: outputURL, options: .atomic)
}

func run() throws {
    var positional: [String] = []
    var width = 3024
    var height = 1964

    var i = 1
    let args = CommandLine.arguments
    while i < args.count {
        switch args[i] {
        case "--width":
            i += 1
            guard i < args.count, let v = Int(args[i]), v > 0 else {
                throw NSError(domain: "ArWallpaper", code: 10, userInfo: [NSLocalizedDescriptionKey: "Invalid --width value"])
            }
            width = v
        case "--height":
            i += 1
            guard i < args.count, let v = Int(args[i]), v > 0 else {
                throw NSError(domain: "ArWallpaper", code: 11, userInfo: [NSLocalizedDescriptionKey: "Invalid --height value"])
            }
            height = v
        default:
            positional.append(args[i])
        }
        i += 1
    }

    guard positional.count == 3 else {
        fputs("Usage: generate-wallpaper <palettes.json> <theme-id> <output.png> [--width 3024] [--height 1964]\n", stderr)
        exit(2)
    }

    let manifestURL = URL(fileURLWithPath: positional[0])
    let themeID = positional[1]
    let outputURL = URL(fileURLWithPath: positional[2])

    let data = try Data(contentsOf: manifestURL)
    let manifest = try JSONDecoder().decode(PaletteManifest.self, from: data)
    guard let theme = manifest.themes.first(where: { $0.id == themeID }) else {
        throw NSError(domain: "ArWallpaper", code: 4, userInfo: [NSLocalizedDescriptionKey: "Unknown theme id: \(themeID)"])
    }
    try renderWallpaper(theme: theme, width: width, height: height, outputURL: outputURL)
}

do {
    try run()
} catch {
    fputs("generate-wallpaper error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
