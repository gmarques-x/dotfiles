import AppKit
import EditorUI
import Foundation
import SwiftUI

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

    public var nsBgColor: NSColor { Self.nsColor(fromHex: bg, fallback: .windowBackgroundColor) }
    public var nsBgDimColor: NSColor { Self.nsColor(fromHex: bgDim, fallback: .underPageBackgroundColor) }
    public var nsBg1Color: NSColor { Self.nsColor(fromHex: bg1, fallback: .controlBackgroundColor) }
    public var nsFgColor: NSColor { Self.nsColor(fromHex: fg, fallback: .labelColor) }
    public var nsGreyColor: NSColor { Self.nsColor(fromHex: grey, fallback: .secondaryLabelColor) }
    public var nsAccentColor: NSColor { Self.nsColor(fromHex: accentHex, fallback: .controlAccentColor) }

    public var asEditorPalette: EditorThemePalette {
        EditorThemePalette(
            id: id,
            name: name,
            mode: mode,
            accent: accent,
            accentHex: accentHex,
            bgDim: bgDim,
            bg: bg,
            bg1: bg1,
            bg2: bg2,
            bg3: bg3,
            fg: fg,
            grey: grey,
            grey2: grey2,
            red: red,
            orange: orange,
            yellow: yellow,
            green: green,
            aqua: aqua,
            blue: blue,
            purple: purple,
            selectionBg: selectionBg
        )
    }

    public static func rgbComponents(fromHex hex: String) -> (r: Double, g: Double, b: Double)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return nil
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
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
    public private(set) var palette: DotfilesThemePalette
    @ObservationIgnored public let themeFileURL: URL
    @ObservationIgnored public var onPaletteChanged: ((DotfilesThemePalette) -> Void)?

    @ObservationIgnored private var dirSource: DispatchSourceFileSystemObject?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?

    public init(themeFileURL: URL = DotfilesThemeMonitor.defaultThemeFileURL()) {
        self.themeFileURL = themeFileURL
        self.palette = DotfilesThemePalette.load(from: themeFileURL) ?? .everforestDark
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
        dirSource = source
        source.resume()
    }

    public func stopWatching() {
        debounceTask?.cancel()
        debounceTask = nil
        if let source = dirSource {
            dirSource = nil
            source.cancel()
        }
    }

    private func scheduleReload() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            self?.reloadNow()
        }
    }
}
