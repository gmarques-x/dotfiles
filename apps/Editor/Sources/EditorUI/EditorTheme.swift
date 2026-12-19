import AppKit
import Foundation
import SwiftUI

/// Active color palette exported by `bin/themes` to `$XDG_STATE_HOME/dotfiles/theme.json`.
public struct EditorThemePalette: Codable, Equatable, Sendable {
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
        case id, name, mode, accent
        case accentHex = "accent_hex"
        case bgDim = "bg_dim"
        case bg, bg1, bg2, bg3, fg, grey, grey2
        case red, orange, yellow, green, aqua, blue, purple
        case selectionBg = "selection_bg"
    }

    public init(
        id: String, name: String, mode: String, accent: String, accentHex: String,
        bgDim: String, bg: String, bg1: String, bg2: String, bg3: String,
        fg: String, grey: String, grey2: String,
        red: String, orange: String, yellow: String, green: String, aqua: String, blue: String, purple: String,
        selectionBg: String
    ) {
        self.id = id; self.name = name; self.mode = mode; self.accent = accent; self.accentHex = accentHex
        self.bgDim = bgDim; self.bg = bg; self.bg1 = bg1; self.bg2 = bg2; self.bg3 = bg3
        self.fg = fg; self.grey = grey; self.grey2 = grey2
        self.red = red; self.orange = orange; self.yellow = yellow; self.green = green
        self.aqua = aqua; self.blue = blue; self.purple = purple; self.selectionBg = selectionBg
    }

    public static let everforestDark = EditorThemePalette(
        id: "everforest-dark", name: "Everforest Dark", mode: "dark", accent: "green", accentHex: "#a7c080",
        bgDim: "#232a2e", bg: "#2d353b", bg1: "#343f44", bg2: "#3d484d", bg3: "#475258",
        fg: "#d3c6aa", grey: "#7a8478", grey2: "#859289",
        red: "#e67e80", orange: "#e69875", yellow: "#dbbc7f", green: "#a7c080",
        aqua: "#83c092", blue: "#7fbbb3", purple: "#d699b6", selectionBg: "#543a48"
    )

    public static func load(from url: URL) -> EditorThemePalette? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EditorThemePalette.self, from: data)
    }

    public var isDark: Bool {
        mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "light"
    }
    public var colorScheme: ColorScheme { isDark ? .dark : .light }
    public var nsAppearance: NSAppearance? { NSAppearance(named: isDark ? .darkAqua : .aqua) }

    public var bgDimColor: Color { Self.swiftColor(bgDim, .black) }
    public var bgColor: Color { Self.swiftColor(bg, .black) }
    public var bg1Color: Color { Self.swiftColor(bg1, .gray) }
    public var bg2Color: Color { Self.swiftColor(bg2, .gray) }
    public var bg3Color: Color { Self.swiftColor(bg3, .gray) }
    public var fgColor: Color { Self.swiftColor(fg, .primary) }
    public var greyColor: Color { Self.swiftColor(grey, .secondary) }
    public var grey2Color: Color { Self.swiftColor(grey2, .secondary) }
    public var accentColor: Color { Self.swiftColor(accentHex, .accentColor) }
    public var redColor: Color { Self.swiftColor(red, .red) }
    public var orangeColor: Color { Self.swiftColor(orange, .orange) }
    public var yellowColor: Color { Self.swiftColor(yellow, .yellow) }
    public var greenColor: Color { Self.swiftColor(green, .green) }
    public var aquaColor: Color { Self.swiftColor(aqua, .teal) }
    public var blueColor: Color { Self.swiftColor(blue, .blue) }
    public var purpleColor: Color { Self.swiftColor(purple, .purple) }
    public var selectionBgColor: Color { Self.swiftColor(selectionBg, .accentColor.opacity(0.25)) }

    public var nsBgDimColor: NSColor { Self.nsColor(bgDim, .underPageBackgroundColor) }
    public var nsBgColor: NSColor { Self.nsColor(bg, .textBackgroundColor) }
    public var nsBg1Color: NSColor { Self.nsColor(bg1, .controlBackgroundColor) }
    public var nsBg2Color: NSColor { Self.nsColor(bg2, .selectedControlColor) }
    public var nsBg3Color: NSColor { Self.nsColor(bg3, .separatorColor) }
    public var nsFgColor: NSColor { Self.nsColor(fg, .labelColor) }
    public var nsGreyColor: NSColor { Self.nsColor(grey, .secondaryLabelColor) }
    public var nsGrey2Color: NSColor { Self.nsColor(grey2, .secondaryLabelColor) }
    public var nsAccentColor: NSColor { Self.nsColor(accentHex, .controlAccentColor) }
    public var nsRedColor: NSColor { Self.nsColor(red, .systemRed) }
    public var nsOrangeColor: NSColor { Self.nsColor(orange, .systemOrange) }
    public var nsYellowColor: NSColor { Self.nsColor(yellow, .systemYellow) }
    public var nsGreenColor: NSColor { Self.nsColor(green, .systemGreen) }
    public var nsAquaColor: NSColor { Self.nsColor(aqua, .systemTeal) }
    public var nsBlueColor: NSColor { Self.nsColor(blue, .systemBlue) }
    public var nsPurpleColor: NSColor { Self.nsColor(purple, .systemPurple) }
    public var nsSelectionBgColor: NSColor { Self.nsColor(selectionBg, .selectedTextBackgroundColor) }

    private static func rgb(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255.0, Double((value >> 8) & 0xFF) / 255.0, Double(value & 0xFF) / 255.0)
    }

    private static func swiftColor(_ hex: String, _ fallback: Color) -> Color {
        guard let c = rgb(hex) else { return fallback }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1.0)
    }

    private static func nsColor(_ hex: String, _ fallback: NSColor) -> NSColor {
        guard let c = rgb(hex) else { return fallback }
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1.0)
    }
}

@MainActor
@Observable
public final class EditorThemeMonitor {
    public private(set) var palette: EditorThemePalette
    @ObservationIgnored public let themeFileURL: URL
    @ObservationIgnored public var onPaletteChanged: ((EditorThemePalette) -> Void)?

    @ObservationIgnored private var dirSource: DispatchSourceFileSystemObject?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?

    public init(themeFileURL: URL = EditorThemeMonitor.defaultThemeFileURL()) {
        self.themeFileURL = themeFileURL
        self.palette = EditorThemePalette.load(from: themeFileURL) ?? .everforestDark
    }

    public static func defaultThemeFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let base: URL
        if let raw = environment["XDG_STATE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            base = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            base = homeDirectory.appendingPathComponent(".local/state", isDirectory: true)
        }
        return base.appendingPathComponent("dotfiles/theme.json", isDirectory: false)
    }

    @discardableResult
    public func reloadNow() -> Bool {
        guard let loaded = EditorThemePalette.load(from: themeFileURL), loaded != palette else { return false }
        palette = loaded
        onPaletteChanged?(loaded)
        return true
    }

    public func startWatching() {
        stopWatching()
        let dir = themeFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .attrib, .extend, .link], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(fd) }
        dirSource = source
        source.resume()
    }

    public func stopWatching() {
        debounceTask?.cancel()
        debounceTask = nil
        dirSource?.cancel()
        dirSource = nil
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
