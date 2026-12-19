import AppKit
import Foundation
import SwiftUI

/// Interactive state for button fill/foreground token lookup.
public enum DotfilesButtonState: Sendable {
    case idle
    case hovered
    case pressed
}

/// Semantic status/accent color families mapped to a `DotfilesThemePalette`.
public enum DotfilesSemanticColor: String, CaseIterable, Codable, Equatable, Sendable {
    case red
    case orange
    case yellow
    case green
    case aqua
    case blue
    case purple
}

/// Active color palette exported by `bin/themes` to `$XDG_STATE_HOME/dotfiles/theme.json`.
public struct DotfilesThemePalette: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let mode: String
    public let accent: String
    public let accentHex: String
    public let bgDim: String
    public let bg: String
    public let bg1: String
    public let bg2: String
    public let bg3: String
    public let fg: String
    public let grey: String
    public let grey2: String
    public let red: String
    public let orange: String
    public let yellow: String
    public let green: String
    public let aqua: String
    public let blue: String
    public let purple: String
    public let selectionBg: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case mode
        case accent
        case accentHex = "accent_hex"
        case bgDim = "bg_dim"
        case bg
        case bg1
        case bg2
        case bg3
        case fg
        case grey
        case grey2
        case red
        case orange
        case yellow
        case green
        case aqua
        case blue
        case purple
        case selectionBg = "selection_bg"
    }

    public init(
        id: String,
        name: String,
        mode: String,
        accent: String,
        accentHex: String,
        bgDim: String,
        bg: String,
        bg1: String,
        bg2: String,
        bg3: String,
        fg: String,
        grey: String,
        grey2: String,
        red: String,
        orange: String,
        yellow: String,
        green: String,
        aqua: String,
        blue: String,
        purple: String,
        selectionBg: String
    ) {
        self.id = id
        self.name = name
        self.mode = mode
        self.accent = accent
        self.accentHex = accentHex
        self.bgDim = bgDim
        self.bg = bg
        self.bg1 = bg1
        self.bg2 = bg2
        self.bg3 = bg3
        self.fg = fg
        self.grey = grey
        self.grey2 = grey2
        self.red = red
        self.orange = orange
        self.yellow = yellow
        self.green = green
        self.aqua = aqua
        self.blue = blue
        self.purple = purple
        self.selectionBg = selectionBg
    }

    /// Canonical fallback matching `themes/palettes.json` default (`everforest-dark`).
    public static let everforestDark = DotfilesThemePalette(
        id: "everforest-dark",
        name: "Everforest Dark",
        mode: "dark",
        accent: "green",
        accentHex: "#a7c080",
        bgDim: "#232a2e",
        bg: "#2d353b",
        bg1: "#343f44",
        bg2: "#3d484d",
        bg3: "#475258",
        fg: "#d3c6aa",
        grey: "#7a8478",
        grey2: "#859289",
        red: "#e67e80",
        orange: "#e69875",
        yellow: "#dbbc7f",
        green: "#a7c080",
        aqua: "#83c092",
        blue: "#7fbbb3",
        purple: "#d699b6",
        selectionBg: "#543a48"
    )

    public static func load(from url: URL) -> DotfilesThemePalette? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(DotfilesThemePalette.self, from: data)
    }

    public var isDark: Bool {
        mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "light"
    }

    public var colorScheme: ColorScheme {
        isDark ? .dark : .light
    }

    public var nsAppearance: NSAppearance? {
        NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    // MARK: - Base SwiftUI Colors

    public var bgDimColor: Color { Self.swiftColor(fromHex: bgDim, fallback: .black) }
    public var bgColor: Color { Self.swiftColor(fromHex: bg, fallback: .black) }
    public var bg1Color: Color { Self.swiftColor(fromHex: bg1, fallback: .gray) }
    public var bg2Color: Color { Self.swiftColor(fromHex: bg2, fallback: .gray) }
    public var bg3Color: Color { Self.swiftColor(fromHex: bg3, fallback: .gray) }
    public var fgColor: Color { Self.swiftColor(fromHex: fg, fallback: .primary) }
    public var greyColor: Color { Self.swiftColor(fromHex: grey, fallback: .secondary) }
    public var grey2Color: Color { Self.swiftColor(fromHex: grey2, fallback: .secondary) }
    public var accentColor: Color { Self.swiftColor(fromHex: accentHex, fallback: .accentColor) }
    public var redColor: Color { Self.swiftColor(fromHex: red, fallback: .red) }
    public var orangeColor: Color { Self.swiftColor(fromHex: orange, fallback: .orange) }
    public var yellowColor: Color { Self.swiftColor(fromHex: yellow, fallback: .yellow) }
    public var greenColor: Color { Self.swiftColor(fromHex: green, fallback: .green) }
    public var aquaColor: Color { Self.swiftColor(fromHex: aqua, fallback: .teal) }
    public var blueColor: Color { Self.swiftColor(fromHex: blue, fallback: .blue) }
    public var purpleColor: Color { Self.swiftColor(fromHex: purple, fallback: .purple) }
    public var selectionBgColor: Color { Self.swiftColor(fromHex: selectionBg, fallback: .accentColor.opacity(0.25)) }

    // MARK: - Base AppKit Colors

    public var nsBgDimColor: NSColor { Self.nsColor(fromHex: bgDim, fallback: .underPageBackgroundColor) }
    public var nsBgColor: NSColor { Self.nsColor(fromHex: bg, fallback: .windowBackgroundColor) }
    public var nsBg1Color: NSColor { Self.nsColor(fromHex: bg1, fallback: .controlBackgroundColor) }
    public var nsBg2Color: NSColor { Self.nsColor(fromHex: bg2, fallback: .selectedControlColor) }
    public var nsBg3Color: NSColor { Self.nsColor(fromHex: bg3, fallback: .separatorColor) }
    public var nsFgColor: NSColor { Self.nsColor(fromHex: fg, fallback: .labelColor) }
    public var nsGreyColor: NSColor { Self.nsColor(fromHex: grey, fallback: .secondaryLabelColor) }
    public var nsGrey2Color: NSColor { Self.nsColor(fromHex: grey2, fallback: .secondaryLabelColor) }
    public var nsAccentColor: NSColor { Self.nsColor(fromHex: accentHex, fallback: .controlAccentColor) }
    public var nsRedColor: NSColor { Self.nsColor(fromHex: red, fallback: .systemRed) }
    public var nsOrangeColor: NSColor { Self.nsColor(fromHex: orange, fallback: .systemOrange) }
    public var nsYellowColor: NSColor { Self.nsColor(fromHex: yellow, fallback: .systemYellow) }
    public var nsGreenColor: NSColor { Self.nsColor(fromHex: green, fallback: .systemGreen) }
    public var nsAquaColor: NSColor { Self.nsColor(fromHex: aqua, fallback: .systemTeal) }
    public var nsBlueColor: NSColor { Self.nsColor(fromHex: blue, fallback: .systemBlue) }
    public var nsPurpleColor: NSColor { Self.nsColor(fromHex: purple, fallback: .systemPurple) }
    public var nsSelectionBgColor: NSColor { Self.nsColor(fromHex: selectionBg, fallback: .selectedTextBackgroundColor) }

    // MARK: - Shared Structural Tokens

    public var dividerColor: Color { bg3Color.opacity(isDark ? 0.55 : 0.70) }
    public var subtleDividerColor: Color { bg3Color.opacity(isDark ? 0.30 : 0.42) }
    public var cardBorderColor: Color { bg3Color.opacity(isDark ? 0.68 : 0.78) }
    public var rowHoverColor: Color { isDark ? bg1Color.opacity(0.72) : bgDimColor.opacity(0.75) }
    public var tableHeaderBgColor: Color { isDark ? bg1Color.opacity(0.60) : bgDimColor.opacity(0.85) }

    // MARK: - Semantic Color Lookup

    public func semanticColor(for semantic: DotfilesSemanticColor) -> Color {
        switch semantic {
        case .red: return redColor
        case .orange: return orangeColor
        case .yellow: return yellowColor
        case .green: return greenColor
        case .aqua: return aquaColor
        case .blue: return blueColor
        case .purple: return purpleColor
        }
    }

    public func nsSemanticColor(for semantic: DotfilesSemanticColor) -> NSColor {
        switch semantic {
        case .red: return nsRedColor
        case .orange: return nsOrangeColor
        case .yellow: return nsYellowColor
        case .green: return nsGreenColor
        case .aqua: return nsAquaColor
        case .blue: return nsBlueColor
        case .purple: return nsPurpleColor
        }
    }

    // MARK: - sRGB Values (WCAG 2.1 Computation)

    public var bgDimSRGB: SRGBColor { SRGBColor(hex: bgDim) ?? .black }
    public var bgSRGB: SRGBColor { SRGBColor(hex: bg) ?? .black }
    public var bg1SRGB: SRGBColor { SRGBColor(hex: bg1) ?? .black }
    public var bg2SRGB: SRGBColor { SRGBColor(hex: bg2) ?? .black }
    public var bg3SRGB: SRGBColor { SRGBColor(hex: bg3) ?? .black }
    public var fgSRGB: SRGBColor { SRGBColor(hex: fg) ?? (isDark ? .white : .black) }
    public var greySRGB: SRGBColor { SRGBColor(hex: grey) ?? (isDark ? .white : .black) }
    public var grey2SRGB: SRGBColor { SRGBColor(hex: grey2) ?? (isDark ? .white : .black) }
    public var accentSRGB: SRGBColor { SRGBColor(hex: accentHex) ?? .black }
    public var redSRGB: SRGBColor { SRGBColor(hex: red) ?? .black }
    public var selectionBgSRGB: SRGBColor { SRGBColor(hex: selectionBg) ?? bg2SRGB }

    public func semanticSRGB(for semantic: DotfilesSemanticColor) -> SRGBColor {
        let hex: String
        switch semantic {
        case .red: hex = red
        case .orange: hex = orange
        case .yellow: hex = yellow
        case .green: hex = green
        case .aqua: hex = aqua
        case .blue: hex = blue
        case .purple: hex = purple
        }
        return SRGBColor(hex: hex) ?? (isDark ? .white : .black)
    }

    private var extremeInkSRGB: SRGBColor { isDark ? .white : .black }

    // MARK: - Luminance-Safe Computed Tokens (>= 4.5:1 WCAG 2.1)

    public var fgOnBgSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(fgSRGB, against: [bgSRGB], blendingToward: extremeInkSRGB)
    }

    public var fgOnBg1SRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(fgSRGB, against: [bg1SRGB], blendingToward: extremeInkSRGB)
    }

    public var fgOnBgDimSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(fgSRGB, against: [bgDimSRGB], blendingToward: extremeInkSRGB)
    }

    public var fgOnSelectionSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(fgSRGB, against: [selectionBgSRGB], blendingToward: extremeInkSRGB)
    }

    public var onAccentSRGB: SRGBColor {
        DotfilesContrast.bestInk(on: accentSRGB, preferredDarkInk: isDark ? bgDimSRGB : nil)
    }

    public var onDangerSRGB: SRGBColor {
        DotfilesContrast.bestInk(on: redSRGB, preferredDarkInk: isDark ? bgDimSRGB : nil)
    }

    public var fgMutedSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(
            grey2SRGB,
            against: [bgSRGB, bg1SRGB, bgDimSRGB],
            blendingToward: fgSRGB
        )
    }

    public var fgSubtleSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(
            greySRGB,
            against: [bgSRGB, bg1SRGB, bgDimSRGB],
            blendingToward: fgSRGB
        )
    }

    public var gutterSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(
            greySRGB,
            against: [bgDimSRGB],
            blendingToward: fgOnBgDimSRGB
        )
    }

    public var accentForegroundSRGB: SRGBColor {
        DotfilesContrast.ensureMinContrast(
            accentSRGB,
            against: [bgSRGB, bg1SRGB, bgDimSRGB],
            blendingToward: extremeInkSRGB
        )
    }

    public func statusForegroundSRGB(for semantic: DotfilesSemanticColor) -> SRGBColor {
        let base = semanticSRGB(for: semantic)
        let pillOnBg = base.composited(over: bgSRGB, alpha: 0.15)
        let pillOnBg1 = base.composited(over: bg1SRGB, alpha: 0.15)
        let pillOnBgDim = base.composited(over: bgDimSRGB, alpha: 0.15)
        return DotfilesContrast.ensureMinContrast(
            base,
            against: [bgSRGB, bg1SRGB, bgDimSRGB, pillOnBg, pillOnBg1, pillOnBgDim],
            blendingToward: extremeInkSRGB
        )
    }

    public func pillForegroundSRGB(for semantic: DotfilesSemanticColor) -> SRGBColor {
        statusForegroundSRGB(for: semantic)
    }

    // MARK: - Interactive Button Contrast Tokens (>= 4.5:1 across idle/hover/pressed)

    public func primaryButtonFillSRGB(state: DotfilesButtonState) -> SRGBColor {
        switch state {
        case .idle:
            return accentSRGB
        case .hovered:
            return accentSRGB.blended(toward: isDark ? bg1SRGB : .black, fraction: 0.10)
        case .pressed:
            return accentSRGB.blended(toward: isDark ? bgDimSRGB : .black, fraction: 0.18)
        }
    }

    public func primaryButtonForegroundSRGB(state: DotfilesButtonState) -> SRGBColor {
        DotfilesContrast.bestInk(
            on: primaryButtonFillSRGB(state: state),
            preferredDarkInk: isDark ? bgDimSRGB : nil
        )
    }

    public func dangerButtonFillSRGB(state: DotfilesButtonState) -> SRGBColor {
        switch state {
        case .idle:
            return redSRGB
        case .hovered:
            return redSRGB.blended(toward: isDark ? bg1SRGB : .black, fraction: 0.10)
        case .pressed:
            return redSRGB.blended(toward: isDark ? bgDimSRGB : .black, fraction: 0.18)
        }
    }

    public func dangerButtonForegroundSRGB(state: DotfilesButtonState) -> SRGBColor {
        DotfilesContrast.bestInk(
            on: dangerButtonFillSRGB(state: state),
            preferredDarkInk: isDark ? bgDimSRGB : nil
        )
    }

    public func secondaryButtonFillSRGB(state: DotfilesButtonState, isActive: Bool) -> SRGBColor {
        if isActive {
            switch state {
            case .idle: return accentSRGB.composited(over: bg1SRGB, alpha: 0.16)
            case .hovered: return accentSRGB.composited(over: bg1SRGB, alpha: 0.22)
            case .pressed: return accentSRGB.composited(over: bg1SRGB, alpha: 0.28)
            }
        }
        switch state {
        case .idle: return bg1SRGB
        case .hovered: return bg2SRGB
        case .pressed: return bg3SRGB
        }
    }

    public func secondaryButtonForegroundSRGB(isActive: Bool) -> SRGBColor {
        let surfaces = [
            secondaryButtonFillSRGB(state: .idle, isActive: isActive),
            secondaryButtonFillSRGB(state: .hovered, isActive: isActive),
            secondaryButtonFillSRGB(state: .pressed, isActive: isActive),
        ]
        return DotfilesContrast.ensureMinContrast(
            fgSRGB,
            against: surfaces,
            blendingToward: extremeInkSRGB
        )
    }

    public func dangerSubtleFillSRGB(state: DotfilesButtonState, over surface: SRGBColor? = nil) -> SRGBColor {
        let base = surface ?? bg1SRGB
        switch state {
        case .idle: return redSRGB.composited(over: base, alpha: 0.15)
        case .hovered: return redSRGB.composited(over: base, alpha: 0.22)
        case .pressed: return redSRGB.composited(over: base, alpha: 0.28)
        }
    }

    public var dangerSubtleForegroundSRGB: SRGBColor {
        let bases = [bgSRGB, bg1SRGB, bgDimSRGB]
        let tintedSurfaces = bases.flatMap { base in
            [
                dangerSubtleFillSRGB(state: .idle, over: base),
                dangerSubtleFillSRGB(state: .hovered, over: base),
                dangerSubtleFillSRGB(state: .pressed, over: base),
            ]
        }
        return DotfilesContrast.ensureMinContrast(
            redSRGB,
            against: bases + tintedSurfaces,
            blendingToward: extremeInkSRGB
        )
    }

    public func ghostButtonFillSRGB(state: DotfilesButtonState, isActive: Bool) -> SRGBColor? {
        if isActive {
            switch state {
            case .idle: return accentSRGB.composited(over: bgSRGB, alpha: 0.16)
            case .hovered: return accentSRGB.composited(over: bgSRGB, alpha: 0.22)
            case .pressed: return accentSRGB.composited(over: bgSRGB, alpha: 0.28)
            }
        }
        switch state {
        case .idle: return nil
        case .hovered: return bg2SRGB.composited(over: bgSRGB, alpha: 0.75)
        case .pressed: return bg2SRGB.composited(over: bgSRGB, alpha: 0.90)
        }
    }

    public func ghostButtonForegroundSRGB(isActive: Bool) -> SRGBColor {
        let bases = [bgSRGB, bg1SRGB, bgDimSRGB]
        if isActive {
            let activeSurfaces = bases.flatMap { base in
                [
                    accentSRGB.composited(over: base, alpha: 0.16),
                    accentSRGB.composited(over: base, alpha: 0.22),
                    accentSRGB.composited(over: base, alpha: 0.28),
                ]
            }
            return DotfilesContrast.ensureMinContrast(
                accentSRGB,
                against: bases + activeSurfaces,
                blendingToward: extremeInkSRGB
            )
        }
        let hoverSurfaces = bases.flatMap { base in
            [
                bg2SRGB.composited(over: base, alpha: 0.75),
                bg2SRGB.composited(over: base, alpha: 0.90),
            ]
        }
        return DotfilesContrast.ensureMinContrast(
            fgSRGB,
            against: bases + [bg2SRGB] + hoverSurfaces,
            blendingToward: extremeInkSRGB
        )
    }

    public func primaryButtonFillColor(state: DotfilesButtonState) -> Color {
        primaryButtonFillSRGB(state: state).swiftUIColor
    }

    public func primaryButtonForegroundColor(state: DotfilesButtonState) -> Color {
        primaryButtonForegroundSRGB(state: state).swiftUIColor
    }

    public func dangerButtonFillColor(state: DotfilesButtonState) -> Color {
        dangerButtonFillSRGB(state: state).swiftUIColor
    }

    public func dangerButtonForegroundColor(state: DotfilesButtonState) -> Color {
        dangerButtonForegroundSRGB(state: state).swiftUIColor
    }

    public func secondaryButtonFillColor(state: DotfilesButtonState, isActive: Bool) -> Color {
        secondaryButtonFillSRGB(state: state, isActive: isActive).swiftUIColor
    }

    public func secondaryButtonForegroundColor(isActive: Bool) -> Color {
        secondaryButtonForegroundSRGB(isActive: isActive).swiftUIColor
    }

    public func dangerSubtleFillColor(state: DotfilesButtonState) -> Color {
        dangerSubtleFillSRGB(state: state).swiftUIColor
    }

    public var dangerSubtleForegroundColor: Color {
        dangerSubtleForegroundSRGB.swiftUIColor
    }

    public func ghostButtonFillColor(state: DotfilesButtonState, isActive: Bool) -> Color {
        ghostButtonFillSRGB(state: state, isActive: isActive)?.swiftUIColor ?? Color.clear
    }

    public func ghostButtonForegroundColor(isActive: Bool) -> Color {
        ghostButtonForegroundSRGB(isActive: isActive).swiftUIColor
    }

    public var fgOnBgColor: Color { fgOnBgSRGB.swiftUIColor }
    public var fgOnBg1Color: Color { fgOnBg1SRGB.swiftUIColor }
    public var fgOnBgDimColor: Color { fgOnBgDimSRGB.swiftUIColor }
    public var fgOnSelectionColor: Color { fgOnSelectionSRGB.swiftUIColor }
    public var onAccentColor: Color { onAccentSRGB.swiftUIColor }
    public var onDangerColor: Color { onDangerSRGB.swiftUIColor }
    public var fgMutedColor: Color { fgMutedSRGB.swiftUIColor }
    public var fgSubtleColor: Color { fgSubtleSRGB.swiftUIColor }
    public var gutterColor: Color { gutterSRGB.swiftUIColor }
    public var accentForegroundColor: Color { accentForegroundSRGB.swiftUIColor }

    public var nsFgOnBgColor: NSColor { fgOnBgSRGB.nsColor }
    public var nsFgOnBg1Color: NSColor { fgOnBg1SRGB.nsColor }
    public var nsFgOnBgDimColor: NSColor { fgOnBgDimSRGB.nsColor }
    public var nsFgOnSelectionColor: NSColor { fgOnSelectionSRGB.nsColor }
    public var nsOnAccentColor: NSColor { onAccentSRGB.nsColor }
    public var nsOnDangerColor: NSColor { onDangerSRGB.nsColor }
    public var nsFgMutedColor: NSColor { fgMutedSRGB.nsColor }
    public var nsFgSubtleColor: NSColor { fgSubtleSRGB.nsColor }
    public var nsGutterColor: NSColor { gutterSRGB.nsColor }
    public var nsAccentForegroundColor: NSColor { accentForegroundSRGB.nsColor }

    public func statusForegroundColor(for semantic: DotfilesSemanticColor) -> Color {
        statusForegroundSRGB(for: semantic).swiftUIColor
    }

    public func nsStatusForegroundColor(for semantic: DotfilesSemanticColor) -> NSColor {
        statusForegroundSRGB(for: semantic).nsColor
    }

    public func pillForegroundColor(for semantic: DotfilesSemanticColor) -> Color {
        pillForegroundSRGB(for: semantic).swiftUIColor
    }

    // MARK: - Hex Parsing

    public static func rgbComponents(fromHex hex: String) -> (r: Double, g: Double, b: Double)? {
        guard let srgb = SRGBColor(hex: hex) else { return nil }
        return (srgb.r, srgb.g, srgb.b)
    }

    private static func swiftColor(fromHex hex: String, fallback: Color) -> Color {
        guard let c = rgbComponents(fromHex: hex) else { return fallback }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1.0)
    }

    private static func nsColor(fromHex hex: String, fallback: NSColor) -> NSColor {
        guard let c = rgbComponents(fromHex: hex) else { return fallback }
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }
}

private struct DotfilesThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: DotfilesThemePalette = .everforestDark
}

public extension EnvironmentValues {
    var dotfilesTheme: DotfilesThemePalette {
        get { self[DotfilesThemeEnvironmentKey.self] }
        set { self[DotfilesThemeEnvironmentKey.self] = newValue }
    }
}

/// Watches `$XDG_STATE_HOME/dotfiles/theme.json` for atomic updates from `bin/themes`.
@MainActor
@Observable
public final class DotfilesThemeMonitor {
    private final class WatcherToken: @unchecked Sendable {
        private let lock = NSLock()
        private var dirSource: DispatchSourceFileSystemObject?
        private var debounceTask: Task<Void, Never>?

        func replaceSource(_ source: DispatchSourceFileSystemObject?) {
            let old = lock.withLock { () -> DispatchSourceFileSystemObject? in
                let prev = dirSource
                dirSource = source
                return prev
            }
            old?.cancel()
        }

        func replaceDebounceTask(_ task: Task<Void, Never>?) {
            let old = lock.withLock { () -> Task<Void, Never>? in
                let prev = debounceTask
                debounceTask = task
                return prev
            }
            old?.cancel()
        }

        func cancelAll() {
            let (source, task) = lock.withLock { () -> (DispatchSourceFileSystemObject?, Task<Void, Never>?) in
                let s = dirSource
                let t = debounceTask
                dirSource = nil
                debounceTask = nil
                return (s, t)
            }
            task?.cancel()
            source?.cancel()
        }
    }

    public private(set) var palette: DotfilesThemePalette
    @ObservationIgnored public let themeFileURL: URL
    @ObservationIgnored public var onPaletteChanged: ((DotfilesThemePalette) -> Void)?

    @ObservationIgnored private let watcherToken = WatcherToken()

    public init(themeFileURL: URL = DotfilesThemeMonitor.defaultThemeFileURL()) {
        self.themeFileURL = themeFileURL
        self.palette = DotfilesThemePalette.load(from: themeFileURL) ?? .everforestDark
    }

    deinit {
        watcherToken.cancelAll()
    }

    public static func defaultThemeFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let stateBase: URL
        if let raw = environment["XDG_STATE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            stateBase = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            stateBase = homeDirectory
                .appendingPathComponent(".local", isDirectory: true)
                .appendingPathComponent("state", isDirectory: true)
        }
        return stateBase
            .appendingPathComponent("dotfiles", isDirectory: true)
            .appendingPathComponent("theme.json", isDirectory: false)
    }

    @discardableResult
    public func reloadNow() -> Bool {
        guard let loaded = DotfilesThemePalette.load(from: themeFileURL), loaded != palette else {
            return false
        }
        palette = loaded
        onPaletteChanged?(loaded)
        return true
    }

    public func startWatching() {
        stopWatching()
        let dirURL = themeFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let fd = open(dirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .attrib, .extend, .link],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduleReload()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        watcherToken.replaceSource(source)
        source.resume()
    }

    public func stopWatching() {
        watcherToken.cancelAll()
    }

    private func scheduleReload() {
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            self?.reloadNow()
        }
        watcherToken.replaceDebounceTask(task)
    }
}
