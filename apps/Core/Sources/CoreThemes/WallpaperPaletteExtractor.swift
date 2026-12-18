import CoreGraphics
import Foundation
import ImageIO

public struct ExtractedWallpaperPalette: Equatable, Sendable {
    public let suggestedAccent: ThemeAccent
    public let dominantSwatches: [String]
    public let entry: ThemeEntry

    public init(suggestedAccent: ThemeAccent, dominantSwatches: [String], entry: ThemeEntry) {
        self.suggestedAccent = suggestedAccent
        self.dominantSwatches = dominantSwatches
        self.entry = entry
    }
}

public enum WallpaperExtractionError: LocalizedError, Equatable, Sendable {
    case unreadableImage(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage(let name):
            return "Could not decode image “\(name)”."
        }
    }
}

/// Deterministic on-device OKLCH color clustering and WCAG contrast-safe theme synthesis.
public enum WallpaperPaletteExtractor {
    private struct RGB: Equatable {
        var r: Double
        var g: Double
        var b: Double
    }

    private struct OKLab: Equatable {
        var l: Double
        var a: Double
        var b: Double
    }

    private struct OKLCH: Equatable {
        var l: Double
        var c: Double
        var h: Double // degrees [0, 360)
    }

    private struct Cluster {
        var center: OKLab
        var weight: Double

        var lch: OKLCH {
            WallpaperPaletteExtractor.oklabToOKLCH(center)
        }
    }

    private static let semanticTargetHues: [(ThemeAccent, Double)] = [
        (.red, 24.0),
        (.orange, 52.0),
        (.yellow, 92.0),
        (.green, 142.0),
        (.aqua, 188.0),
        (.blue, 248.0),
        (.purple, 306.0)
    ]

    public static func cleanedThemeName(from url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let replaced = stem
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
        let words = replaced.split(whereSeparator: \.isWhitespace).map { part in
            part.prefix(1).uppercased() + part.dropFirst()
        }
        return words.isEmpty ? "Custom Theme" : words.joined(separator: " ")
    }

    public static func extract(
        fromImageURL url: URL,
        name: String,
        id: String,
        mode: ThemeMode,
        accentOverride: ThemeAccent? = nil
    ) throws -> ExtractedWallpaperPalette {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw WallpaperExtractionError.unreadableImage(url.lastPathComponent)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw WallpaperExtractionError.unreadableImage(url.lastPathComponent)
        }
        return extract(from: cgImage, name: name, id: id, mode: mode, accentOverride: accentOverride)
    }

    public static func extract(
        from cgImage: CGImage,
        name: String,
        id: String,
        mode: ThemeMode,
        accentOverride: ThemeAccent? = nil
    ) -> ExtractedWallpaperPalette {
        let samples = samplePixelsOKLab(from: cgImage, maxDimension: 120)
        let clusters = deterministicKMeans(samples: samples, k: 10, iterations: 12)

        let dominantSwatches = clusters.prefix(6).map { rgbToHex(oklabToSRGBGamutClamped($0.center)) }

        // Determine dominant background hue and chromatic temperature
        let sortedByWeight = clusters.sorted { $0.weight > $1.weight }
        let chromaticClusters = clusters.filter { $0.lch.c >= 0.035 }
            .sorted { ($0.weight * pow($0.lch.c, 1.25)) > ($1.weight * pow($1.lch.c, 1.25)) }

        let primaryChromatic = chromaticClusters.first
        let bgAnchor = sortedByWeight.first(where: { $0.lch.c >= 0.012 }) ?? primaryChromatic ?? sortedByWeight.first
        let bgHue = bgAnchor?.lch.h ?? 220.0
        let bgChromaRaw = bgAnchor?.lch.c ?? 0.0
        let isNearMonochrome = primaryChromatic == nil

        // Synthesize surface ramp (bg_dim -> bg3) with restrained, comfortable tint
        let surfaceChromaCap = mode == .dark ? 0.024 : 0.016
        let surfaceChroma = isNearMonochrome ? 0.004 : min(surfaceChromaCap, max(0.010, bgChromaRaw * 0.22))

        let bgDimL: Double = mode == .dark ? 0.21 : 0.925
        let bgL: Double = mode == .dark ? 0.255 : 0.962
        let bg1L: Double = mode == .dark ? 0.305 : 0.905
        let bg2L: Double = mode == .dark ? 0.355 : 0.845
        let bg3L: Double = mode == .dark ? 0.415 : 0.775

        let bgDimRGB = oklchToSRGBGamutClamped(OKLCH(l: bgDimL, c: surfaceChroma * 0.9, h: bgHue))
        let bgRGB = oklchToSRGBGamutClamped(OKLCH(l: bgL, c: surfaceChroma, h: bgHue))
        let bg1RGB = oklchToSRGBGamutClamped(OKLCH(l: bg1L, c: surfaceChroma * 1.05, h: bgHue))
        let bg2RGB = oklchToSRGBGamutClamped(OKLCH(l: bg2L, c: surfaceChroma * 1.1, h: bgHue))
        let bg3RGB = oklchToSRGBGamutClamped(OKLCH(l: bg3L, c: surfaceChroma * 1.1, h: bgHue))

        // Foreground & muted neutrals verified against WCAG contrast floors
        let fgBase = OKLCH(l: mode == .dark ? 0.87 : 0.27, c: isNearMonochrome ? 0.004 : 0.016, h: bgHue)
        let fgRGB = ensureContrast(fgBase, against: bgRGB, minRatio: 7.2, mode: mode)

        let grey2Base = OKLCH(l: mode == .dark ? 0.68 : 0.44, c: isNearMonochrome ? 0.004 : 0.018, h: bgHue)
        let grey2RGB = ensureContrast(grey2Base, against: bgRGB, minRatio: 4.6, mode: mode)

        let greyBase = OKLCH(l: mode == .dark ? 0.58 : 0.52, c: isNearMonochrome ? 0.004 : 0.016, h: bgHue)
        let greyRGB = ensureContrast(greyBase, against: bgRGB, minRatio: 3.3, mode: mode)

        // Semantic hues: pull toward nearby chromatic clusters from the wallpaper while preserving recognizability
        let avgChroma: Double = {
            if chromaticClusters.isEmpty {
                return mode == .dark ? 0.105 : 0.125
            }
            let top = chromaticClusters.prefix(4)
            let mean = top.map(\.lch.c).reduce(0, +) / Double(top.count)
            return mode == .dark
                ? clamp(mean, min: 0.095, max: 0.145)
                : clamp(mean, min: 0.105, max: 0.155)
        }()
        let dominantChromaticHue = primaryChromatic?.lch.h ?? bgHue

        var semanticRGB: [ThemeAccent: RGB] = [:]
        for (slot, targetHue) in semanticTargetHues {
            let matching = chromaticClusters.first { angularDistance($0.lch.h, targetHue) <= 34.0 }
            let slotHue: Double
            let slotChroma: Double
            if let match = matching {
                slotHue = blendHue(from: targetHue, to: match.lch.h, fraction: 0.62)
                slotChroma = mode == .dark
                    ? clamp(match.lch.c, min: 0.095, max: 0.155)
                    : clamp(match.lch.c, min: 0.105, max: 0.165)
            } else {
                // Subtle nudge toward the wallpaper's chromatic warmth/coolness
                slotHue = blendHue(from: targetHue, to: dominantChromaticHue, fraction: 0.08)
                slotChroma = avgChroma
            }

            let baseLightness: Double
            if mode == .dark {
                baseLightness = (slot == .yellow || slot == .green || slot == .aqua) ? 0.78 : 0.73
            } else {
                baseLightness = (slot == .yellow || slot == .orange) ? 0.50 : 0.48
            }
            semanticRGB[slot] = ensureContrast(
                OKLCH(l: baseLightness, c: slotChroma, h: slotHue),
                against: bgRGB,
                minRatio: 4.6,
                mode: mode
            )
        }

        // Choose suggested primary accent closest to highest-salience chromatic cluster
        let suggestedAccent: ThemeAccent
        if let primary = primaryChromatic {
            suggestedAccent = semanticTargetHues.min {
                angularDistance($0.1, primary.lch.h) < angularDistance($1.1, primary.lch.h)
            }?.0 ?? .blue
        } else {
            suggestedAccent = .blue
        }
        let activeAccent = accentOverride ?? suggestedAccent
        let accentRGB = semanticRGB[activeAccent] ?? semanticRGB[.blue]!

        // Selection background: gentle blend of bg2 + accent
        let selectionRGB = mixRGB(bg2RGB, accentRGB, fraction: mode == .dark ? 0.28 : 0.22)

        let redRGB = semanticRGB[.red]!
        let orangeRGB = semanticRGB[.orange]!
        let yellowRGB = semanticRGB[.yellow]!
        let greenRGB = semanticRGB[.green]!
        let aquaRGB = semanticRGB[.aqua]!
        let blueRGB = semanticRGB[.blue]!
        let purpleRGB = semanticRGB[.purple]!

        // Build ANSI 16 palette (0..7 normal, 8..15 bright)
        let ansiNormal: [RGB] = [
            mode == .dark ? bg2RGB : fgRGB,
            redRGB,
            greenRGB,
            yellowRGB,
            blueRGB,
            purpleRGB,
            aquaRGB,
            mode == .dark ? fgRGB : bg2RGB
        ]
        let brightShift: Double = mode == .dark ? 0.05 : -0.05
        let ansiBright: [RGB] = [
            greyRGB,
            shiftLightness(redRGB, delta: brightShift),
            shiftLightness(greenRGB, delta: brightShift),
            shiftLightness(yellowRGB, delta: brightShift),
            shiftLightness(blueRGB, delta: brightShift),
            shiftLightness(purpleRGB, delta: brightShift),
            shiftLightness(aquaRGB, delta: brightShift),
            mode == .dark ? shiftLightness(fgRGB, delta: 0.05) : bgRGB
        ]
        let ansiHex = (ansiNormal + ansiBright).map(rgbToHex)

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = ThemeEntry(
            id: id,
            family: id,
            name: cleanName.isEmpty ? "Custom Theme" : cleanName,
            mode: mode,
            accent: activeAccent.rawValue,
            bgDim: rgbToHex(bgDimRGB),
            bg: rgbToHex(bgRGB),
            bg1: rgbToHex(bg1RGB),
            bg2: rgbToHex(bg2RGB),
            bg3: rgbToHex(bg3RGB),
            fg: rgbToHex(fgRGB),
            grey: rgbToHex(greyRGB),
            grey2: rgbToHex(grey2RGB),
            red: rgbToHex(redRGB),
            orange: rgbToHex(orangeRGB),
            yellow: rgbToHex(yellowRGB),
            green: rgbToHex(greenRGB),
            aqua: rgbToHex(aquaRGB),
            blue: rgbToHex(blueRGB),
            purple: rgbToHex(purpleRGB),
            selectionBg: rgbToHex(selectionRGB),
            ansi: ansiHex,
            ghostty: nil,
            bat: "ansi",
            yazi: "",
            nvimColorscheme: mode == .dark ? "habamax" : "lunaperche",
            nvimPre: "",
            vimColorscheme: mode == .dark ? "habamax" : "lunaperche",
            vimPre: "",
            vimPlugin: "",
            wallpaper: nil,
            custom: true
        )

        return ExtractedWallpaperPalette(
            suggestedAccent: suggestedAccent,
            dominantSwatches: dominantSwatches,
            entry: entry
        )
    }

    public static func contrastRatio(hexA: String, hexB: String) -> Double {
        let a = parseHex(hexA)
        let b = parseHex(hexB)
        return contrastRatio(rgbA: a, rgbB: b)
    }

    // MARK: - Pixel Sampling & Deterministic k-means++

    private static func samplePixelsOKLab(from image: CGImage, maxDimension: Int) -> [OKLab] {
        let srcW = max(1, image.width)
        let srcH = max(1, image.height)
        let scale = min(1.0, Double(maxDimension) / Double(max(srcW, srcH)))
        let width = max(1, Int((Double(srcW) * scale).rounded()))
        let height = max(1, Int((Double(srcH) * scale).rounded()))

        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return [srgbToOKLab(RGB(r: 0.18, g: 0.22, b: 0.25))]
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var samples: [OKLab] = []
        samples.reserveCapacity(width * height)
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let alpha = buffer[i + 3]
            guard alpha >= 128 else { continue }
            let aScale = Double(alpha) / 255.0
            let r = clamp((Double(buffer[i]) / 255.0) / aScale, min: 0, max: 1)
            let g = clamp((Double(buffer[i + 1]) / 255.0) / aScale, min: 0, max: 1)
            let b = clamp((Double(buffer[i + 2]) / 255.0) / aScale, min: 0, max: 1)
            samples.append(srgbToOKLab(RGB(r: r, g: g, b: b)))
        }

        if samples.isEmpty {
            return [srgbToOKLab(RGB(r: 0.18, g: 0.22, b: 0.25))]
        }
        return samples
    }

    private static func deterministicKMeans(samples: [OKLab], k: Int, iterations: Int) -> [Cluster] {
        guard !samples.isEmpty else { return [] }
        let clusterCount = min(k, samples.count)

        // Deterministic farthest-point k-means++ seeding (zero randomness -> 100% deterministic)
        var centers: [OKLab] = [samples[samples.count / 2]]
        var minDistSq = [Double](repeating: Double.infinity, count: samples.count)

        while centers.count < clusterCount {
            let latest = centers[centers.count - 1]
            var farthestIdx = 0
            var farthestDist = -1.0
            for i in 0..<samples.count {
                let d = distSq(samples[i], latest)
                if d < minDistSq[i] {
                    minDistSq[i] = d
                }
                if minDistSq[i] > farthestDist {
                    farthestDist = minDistSq[i]
                    farthestIdx = i
                }
            }
            if farthestDist <= 1e-12 {
                break
            }
            centers.append(samples[farthestIdx])
        }

        var counts = [Int](repeating: 0, count: centers.count)
        for _ in 0..<iterations {
            var sumL = [Double](repeating: 0, count: centers.count)
            var sumA = [Double](repeating: 0, count: centers.count)
            var sumB = [Double](repeating: 0, count: centers.count)
            counts = [Int](repeating: 0, count: centers.count)

            for s in samples {
                var bestIdx = 0
                var bestDist = distSq(s, centers[0])
                for cIdx in 1..<centers.count {
                    let d = distSq(s, centers[cIdx])
                    if d < bestDist {
                        bestDist = d
                        bestIdx = cIdx
                    }
                }
                sumL[bestIdx] += s.l
                sumA[bestIdx] += s.a
                sumB[bestIdx] += s.b
                counts[bestIdx] += 1
            }

            for cIdx in 0..<centers.count where counts[cIdx] > 0 {
                let n = Double(counts[cIdx])
                centers[cIdx] = OKLab(l: sumL[cIdx] / n, a: sumA[cIdx] / n, b: sumB[cIdx] / n)
            }
        }

        let total = Double(max(1, samples.count))
        var result: [Cluster] = []
        for idx in 0..<centers.count where counts[idx] > 0 {
            result.append(Cluster(center: centers[idx], weight: Double(counts[idx]) / total))
        }
        return result.sorted { $0.weight > $1.weight }
    }

    private static func distSq(_ a: OKLab, _ b: OKLab) -> Double {
        let dl = a.l - b.l
        let da = a.a - b.a
        let db = a.b - b.b
        return dl * dl + da * da + db * db
    }

    // MARK: - Contrast & OKLab / OKLCH Color Math

    private static func ensureContrast(_ lch: OKLCH, against bg: RGB, minRatio: Double, mode: ThemeMode) -> RGB {
        let initial = oklchToSRGBGamutClamped(lch)
        if contrastRatio(rgbA: initial, rgbB: bg) >= minRatio {
            return initial
        }

        var lo = mode == .dark ? lch.l : 0.04
        var hi = mode == .dark ? 0.99 : lch.l
        var best = oklchToSRGBGamutClamped(OKLCH(l: mode == .dark ? 0.99 : 0.04, c: lch.c * 0.5, h: lch.h))

        for _ in 0..<18 {
            let mid = (lo + hi) * 0.5
            let candidate = oklchToSRGBGamutClamped(OKLCH(l: mid, c: lch.c, h: lch.h))
            let ratio = contrastRatio(rgbA: candidate, rgbB: bg)
            if ratio >= minRatio {
                best = candidate
                if mode == .dark {
                    hi = mid
                } else {
                    lo = mid
                }
            } else {
                if mode == .dark {
                    lo = mid
                } else {
                    hi = mid
                }
            }
        }

        if contrastRatio(rgbA: best, rgbB: bg) >= minRatio {
            return best
        }
        // Final extreme neutral fallback guaranteeing contrast floor
        let fallback = mode == .dark ? RGB(r: 0.97, g: 0.97, b: 0.98) : RGB(r: 0.05, g: 0.05, b: 0.06)
        return contrastRatio(rgbA: fallback, rgbB: bg) >= contrastRatio(rgbA: best, rgbB: bg) ? fallback : best
    }

    private static func shiftLightness(_ rgb: RGB, delta: Double) -> RGB {
        var lch = oklabToOKLCH(srgbToOKLab(rgb))
        lch.l = clamp(lch.l + delta, min: 0.05, max: 0.98)
        return oklchToSRGBGamutClamped(lch)
    }

    private static func mixRGB(_ a: RGB, _ b: RGB, fraction: Double) -> RGB {
        let f = clamp(fraction, min: 0, max: 1)
        return RGB(
            r: a.r + (b.r - a.r) * f,
            g: a.g + (b.g - a.g) * f,
            b: a.b + (b.b - a.b) * f
        )
    }

    private static func srgbToLinear(_ c: Double) -> Double {
        let clamped = clamp(c, min: 0, max: 1)
        return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
    }

    private static func linearToSRGB(_ c: Double) -> Double {
        let clamped = clamp(c, min: 0, max: 1)
        return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    private static func relativeLuminance(_ rgb: RGB) -> Double {
        0.2126 * srgbToLinear(rgb.r) + 0.7152 * srgbToLinear(rgb.g) + 0.0722 * srgbToLinear(rgb.b)
    }

    private static func contrastRatio(rgbA: RGB, rgbB: RGB) -> Double {
        let la = relativeLuminance(rgbA)
        let lb = relativeLuminance(rgbB)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func srgbToOKLab(_ rgb: RGB) -> OKLab {
        let r = srgbToLinear(rgb.r)
        let g = srgbToLinear(rgb.g)
        let b = srgbToLinear(rgb.b)

        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b

        let l_ = cbrt(max(0.0, l))
        let m_ = cbrt(max(0.0, m))
        let s_ = cbrt(max(0.0, s))

        return OKLab(
            l: 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            a: 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            b: 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        )
    }

    private static func oklabToLinearRGB(_ lab: OKLab) -> RGB {
        let l_ = lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b
        let m_ = lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b
        let s_ = lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b

        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_

        return RGB(
            r: 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            g: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            b: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    private static func oklabToOKLCH(_ lab: OKLab) -> OKLCH {
        let c = sqrt(lab.a * lab.a + lab.b * lab.b)
        var h = atan2(lab.b, lab.a) * 180.0 / .pi
        if h < 0 { h += 360.0 }
        return OKLCH(l: lab.l, c: c, h: h)
    }

    private static func oklchToOKLab(_ lch: OKLCH) -> OKLab {
        let rad = lch.h * .pi / 180.0
        return OKLab(l: lch.l, a: lch.c * cos(rad), b: lch.c * sin(rad))
    }

    private static func oklabToSRGBGamutClamped(_ lab: OKLab) -> RGB {
        oklchToSRGBGamutClamped(oklabToOKLCH(lab))
    }

    private static func oklchToSRGBGamutClamped(_ lch: OKLCH) -> RGB {
        let safeL = clamp(lch.l, min: 0, max: 1)
        let direct = oklabToLinearRGB(oklchToOKLab(OKLCH(l: safeL, c: max(0, lch.c), h: lch.h)))
        if isInUnitGamut(direct) {
            return RGB(r: linearToSRGB(direct.r), g: linearToSRGB(direct.g), b: linearToSRGB(direct.b))
        }

        var lo = 0.0
        var hi = max(0.0, lch.c)
        var best = oklabToLinearRGB(OKLab(l: safeL, a: 0, b: 0))
        for _ in 0..<14 {
            let mid = (lo + hi) * 0.5
            let candidate = oklabToLinearRGB(oklchToOKLab(OKLCH(l: safeL, c: mid, h: lch.h)))
            if isInUnitGamut(candidate) {
                best = candidate
                lo = mid
            } else {
                hi = mid
            }
        }
        return RGB(
            r: linearToSRGB(clamp(best.r, min: 0, max: 1)),
            g: linearToSRGB(clamp(best.g, min: 0, max: 1)),
            b: linearToSRGB(clamp(best.b, min: 0, max: 1))
        )
    }

    private static func isInUnitGamut(_ rgb: RGB) -> Bool {
        rgb.r >= -1e-4 && rgb.r <= 1.0001 &&
        rgb.g >= -1e-4 && rgb.g <= 1.0001 &&
        rgb.b >= -1e-4 && rgb.b <= 1.0001
    }

    private static func angularDistance(_ a: Double, _ b: Double) -> Double {
        let diff = abs(a - b).truncatingRemainder(dividingBy: 360.0)
        return diff > 180.0 ? 360.0 - diff : diff
    }

    private static func blendHue(from a: Double, to b: Double, fraction: Double) -> Double {
        var delta = (b - a).truncatingRemainder(dividingBy: 360.0)
        if delta > 180.0 { delta -= 360.0 }
        if delta < -180.0 { delta += 360.0 }
        var result = (a + delta * fraction).truncatingRemainder(dividingBy: 360.0)
        if result < 0 { result += 360.0 }
        return result
    }

    private static func rgbToHex(_ rgb: RGB) -> String {
        let r = Int((clamp(rgb.r, min: 0, max: 1) * 255.0).rounded())
        let g = Int((clamp(rgb.g, min: 0, max: 1) * 255.0).rounded())
        let b = Int((clamp(rgb.b, min: 0, max: 1) * 255.0).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    private static func parseHex(_ hex: String) -> RGB {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\n\r"))
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else {
            return RGB(r: 0, g: 0, b: 0)
        }
        return RGB(
            r: Double((val >> 16) & 0xFF) / 255.0,
            g: Double((val >> 8) & 0xFF) / 255.0,
            b: Double(val & 0xFF) / 255.0
        )
    }

    private static func clamp(_ v: Double, min lo: Double, max hi: Double) -> Double {
        Swift.min(hi, Swift.max(lo, v))
    }
}
