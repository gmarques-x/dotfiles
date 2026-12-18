import Foundation

public enum ThemeMode: String, Codable, CaseIterable, Hashable, Sendable {
    case dark
    case light

    public var label: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

public enum ThemeAccent: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case red
    case orange
    case yellow
    case green
    case aqua
    case blue
    case purple

    public var id: String { rawValue }

    public var label: String {
        rawValue.capitalized
    }
}

public struct ThemeEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var family: String
    public var name: String
    public var mode: ThemeMode
    public var accent: String
    public var bgDim: String
    public var bg: String
    public var bg1: String
    public var bg2: String
    public var bg3: String
    public var fg: String
    public var grey: String
    public var grey2: String
    public var red: String
    public var orange: String
    public var yellow: String
    public var green: String
    public var aqua: String
    public var blue: String
    public var purple: String
    public var selectionBg: String
    public var ansi: [String]
    public var ghostty: String?
    public var bat: String?
    public var yazi: String?
    public var nvimColorscheme: String?
    public var nvimPre: String?
    public var vimColorscheme: String?
    public var vimPre: String?
    public var vimPlugin: String?
    public var diffDel: String?
    public var diffDel2: String?
    public var diffAdd: String?
    public var diffAdd2: String?
    public var wallpaper: String?
    public var custom: Bool?

    public enum CodingKeys: String, CodingKey {
        case id
        case family
        case name
        case mode
        case accent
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
        case ansi
        case ghostty
        case bat
        case yazi
        case nvimColorscheme = "nvim_colorscheme"
        case nvimPre = "nvim_pre"
        case vimColorscheme = "vim_colorscheme"
        case vimPre = "vim_pre"
        case vimPlugin = "vim_plugin"
        case diffDel = "diff_del"
        case diffDel2 = "diff_del2"
        case diffAdd = "diff_add"
        case diffAdd2 = "diff_add2"
        case wallpaper
        case custom
    }

    public init(
        id: String,
        family: String,
        name: String,
        mode: ThemeMode,
        accent: String,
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
        selectionBg: String,
        ansi: [String],
        ghostty: String? = nil,
        bat: String? = "ansi",
        yazi: String? = "",
        nvimColorscheme: String? = nil,
        nvimPre: String? = "",
        vimColorscheme: String? = nil,
        vimPre: String? = "",
        vimPlugin: String? = "",
        diffDel: String? = nil,
        diffDel2: String? = nil,
        diffAdd: String? = nil,
        diffAdd2: String? = nil,
        wallpaper: String? = nil,
        custom: Bool? = nil
    ) {
        self.id = id
        self.family = family
        self.name = name
        self.mode = mode
        self.accent = accent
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
        self.ansi = ansi
        self.ghostty = ghostty
        self.bat = bat
        self.yazi = yazi
        self.nvimColorscheme = nvimColorscheme
        self.nvimPre = nvimPre
        self.vimColorscheme = vimColorscheme
        self.vimPre = vimPre
        self.vimPlugin = vimPlugin
        self.diffDel = diffDel
        self.diffDel2 = diffDel2
        self.diffAdd = diffAdd
        self.diffAdd2 = diffAdd2
        self.wallpaper = wallpaper
        self.custom = custom
    }

    public var isCustom: Bool {
        custom == true
    }

    public var accentHex: String {
        switch accent.lowercased() {
        case "red", "pink": return red
        case "orange": return orange
        case "yellow": return yellow
        case "green": return green
        case "aqua": return aqua
        case "blue": return blue
        case "purple": return purple
        case "graphite": return grey
        default: return blue
        }
    }

    public func hex(for accent: ThemeAccent) -> String {
        switch accent {
        case .red: return red
        case .orange: return orange
        case .yellow: return yellow
        case .green: return green
        case .aqua: return aqua
        case .blue: return blue
        case .purple: return purple
        }
    }

    public var semanticSwatches: [String] {
        [red, orange, yellow, green, aqua, blue, purple]
    }

    public var previewSwatches: [String] {
        [bg, fg, red, orange, yellow, green, aqua, blue, purple]
    }
}

public struct BuiltInPaletteManifest: Codable, Sendable {
    public let version: Int?
    public let `default`: String?
    public let themes: [ThemeEntry]
}

public struct ThemeShelfRecord: Codable, Equatable, Sendable {
    public var selected: String?
    public var wallpapers: [String]

    public init(selected: String? = nil, wallpapers: [String] = []) {
        self.selected = selected
        self.wallpapers = wallpapers
    }
}

public struct UserThemesStoreFile: Codable, Equatable, Sendable {
    public var version: Int
    public var customThemes: [ThemeEntry]
    public var shelves: [String: ThemeShelfRecord]

    public enum CodingKeys: String, CodingKey {
        case version
        case customThemes = "custom_themes"
        case shelves
    }

    public init(
        version: Int = 1,
        customThemes: [ThemeEntry] = [],
        shelves: [String: ThemeShelfRecord] = [:]
    ) {
        self.version = version
        self.customThemes = customThemes
        self.shelves = shelves
    }
}

public struct WallpaperItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let relativePath: String
    public let fileURL: URL
    public let isBuiltIn: Bool
    public let displayName: String

    public init(
        id: String,
        relativePath: String,
        fileURL: URL,
        isBuiltIn: Bool,
        displayName: String
    ) {
        self.id = id
        self.relativePath = relativePath
        self.fileURL = fileURL
        self.isBuiltIn = isBuiltIn
        self.displayName = displayName
    }
}

public struct ThemeCatalogSnapshot: Equatable, Sendable {
    public let builtInThemes: [ThemeEntry]
    public let customThemes: [ThemeEntry]
    public let activeThemeID: String
    public let shelves: [String: [WallpaperItem]]
    public let selectedWallpaperID: [String: String]

    public init(
        builtInThemes: [ThemeEntry],
        customThemes: [ThemeEntry],
        activeThemeID: String,
        shelves: [String: [WallpaperItem]],
        selectedWallpaperID: [String: String]
    ) {
        self.builtInThemes = builtInThemes
        self.customThemes = customThemes
        self.activeThemeID = activeThemeID
        self.shelves = shelves
        self.selectedWallpaperID = selectedWallpaperID
    }

    public var allThemes: [ThemeEntry] {
        builtInThemes + customThemes
    }

    public func theme(for id: String) -> ThemeEntry? {
        allThemes.first { $0.id == id }
    }

    public func wallpapers(for themeID: String) -> [WallpaperItem] {
        shelves[themeID] ?? []
    }

    public func selectedWallpaper(for themeID: String) -> WallpaperItem? {
        let items = wallpapers(for: themeID)
        if let selectedID = selectedWallpaperID[themeID],
           let match = items.first(where: { $0.id == selectedID }) {
            return match
        }
        return items.first
    }
}

public struct ThemeApplyEvent: Codable, Equatable, Sendable {
    public let target: String
    public let status: String
    public let detail: String

    public init(target: String, status: String, detail: String) {
        self.target = target
        self.status = status
        self.detail = detail
    }
}
