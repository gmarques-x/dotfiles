import Foundation
import ImageIO

public enum ThemeCatalogError: LocalizedError, Equatable, Sendable {
    case unsupportedImage(String)
    case themeNotFound(String)
    case cannotDeleteBuiltInTheme(String)
    case cannotDeleteBuiltInWallpaper(String)
    case cannotDeleteLastCustomWallpaper(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedImage(let name):
            return "“\(name)” is not a supported or readable image file."
        case .themeNotFound(let id):
            return "Theme “\(id)” was not found."
        case .cannotDeleteBuiltInTheme(let id):
            return "Built-in theme “\(id)” cannot be deleted."
        case .cannotDeleteBuiltInWallpaper(let name):
            return "Built-in default wallpaper “\(name)” cannot be deleted."
        case .cannotDeleteLastCustomWallpaper(let id):
            return "Custom theme “\(id)” must keep at least one wallpaper."
        }
    }
}

/// Manages built-in themes (`themes/palettes.json`) merged with XDG user themes & per-theme wallpaper shelves.
public final class ThemeCatalogStore: @unchecked Sendable {
    public static let canonicalDefaultThemeID = "everforest-dark"
    public static let supportedImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "webp", "tiff", "tif"
    ]

    public let paths: DotfilesPaths
    private let fileManager: FileManager

    public init(paths: DotfilesPaths = .resolve(), fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    public static func isSupportedImageURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        guard supportedImageExtensions.contains(ext) else { return false }
        if FileManager.default.fileExists(atPath: url.path) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) > 0 else {
                return false
            }
        }
        return true
    }

    public func loadSnapshot() -> ThemeCatalogSnapshot {
        let builtIns = loadBuiltInThemes()
        let builtInIDs = Set(builtIns.map(\.id))
        let userStore = loadUserStore()

        var seenCustomIDs = Set<String>()
        let customThemes: [ThemeEntry] = userStore.customThemes.compactMap { raw in
            let cid = raw.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cid.isEmpty,
                  !builtInIDs.contains(cid),
                  !seenCustomIDs.contains(cid),
                  raw.ansi.count == 16 else {
                return nil
            }
            seenCustomIDs.insert(cid)
            var normalized = raw
            normalized.custom = true
            return normalized
        }

        let all = builtIns + customThemes
        let validIDs = Set(all.map(\.id))

        let activeID = readActiveThemeID(validIDs: validIDs)

        var shelves: [String: [WallpaperItem]] = [:]
        var selectedIDs: [String: String] = [:]

        for theme in all {
            var items: [WallpaperItem] = []
            var seenRel = Set<String>()

            if !theme.isCustom {
                if let builtInURL = resolveBuiltInWallpaperURL(for: theme) {
                    let rel = theme.wallpaper ?? "wallpapers/\(theme.id).jpg"
                    items.append(
                        WallpaperItem(
                            id: "default",
                            relativePath: rel,
                            fileURL: builtInURL,
                            isBuiltIn: true,
                            displayName: "Default"
                        )
                    )
                    seenRel.insert(rel)
                }
            } else if let primaryRel = theme.wallpaper, !primaryRel.isEmpty,
                      let primaryURL = resolveUserWallpaperURL(relativePath: primaryRel) {
                items.append(
                    WallpaperItem(
                        id: primaryRel,
                        relativePath: primaryRel,
                        fileURL: primaryURL,
                        isBuiltIn: false,
                        displayName: cleanedDisplayName(for: primaryURL)
                    )
                )
                seenRel.insert(primaryRel)
            }

            let shelfRecord = userStore.shelves[theme.id]
            if let extraRelPaths = shelfRecord?.wallpapers {
                for rel in extraRelPaths {
                    guard !rel.isEmpty, !seenRel.contains(rel),
                          let url = resolveUserWallpaperURL(relativePath: rel) else {
                        continue
                    }
                    items.append(
                        WallpaperItem(
                            id: rel,
                            relativePath: rel,
                            fileURL: url,
                            isBuiltIn: false,
                            displayName: cleanedDisplayName(for: url)
                        )
                    )
                    seenRel.insert(rel)
                }
            }

            shelves[theme.id] = items

            if let rawSelected = shelfRecord?.selected?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawSelected.isEmpty {
                if rawSelected == "default", items.contains(where: { $0.id == "default" }) {
                    selectedIDs[theme.id] = "default"
                } else if let match = items.first(where: { $0.id == rawSelected || $0.relativePath == rawSelected }) {
                    selectedIDs[theme.id] = match.id
                } else if let first = items.first {
                    selectedIDs[theme.id] = first.id
                }
            } else if let first = items.first {
                selectedIDs[theme.id] = first.id
            }
        }

        return ThemeCatalogSnapshot(
            builtInThemes: builtIns,
            customThemes: customThemes,
            activeThemeID: activeID,
            shelves: shelves,
            selectedWallpaperID: selectedIDs
        )
    }

    @discardableResult
    public func addWallpaper(from sourceURL: URL, toThemeID themeID: String) throws -> WallpaperItem {
        guard Self.isSupportedImageURL(sourceURL), fileManager.fileExists(atPath: sourceURL.path) else {
            throw ThemeCatalogError.unsupportedImage(sourceURL.lastPathComponent)
        }
        let snapshot = loadSnapshot()
        guard snapshot.theme(for: themeID) != nil else {
            throw ThemeCatalogError.themeNotFound(themeID)
        }

        let copied = try copyImageIntoUserWallpapers(sourceURL: sourceURL, prefix: themeID)
        var store = loadUserStore()
        var shelf = store.shelves[themeID] ?? ThemeShelfRecord()
        if !shelf.wallpapers.contains(copied.relativePath) {
            shelf.wallpapers.append(copied.relativePath)
        }
        shelf.selected = copied.relativePath
        store.shelves[themeID] = shelf
        try saveUserStore(store)

        return WallpaperItem(
            id: copied.relativePath,
            relativePath: copied.relativePath,
            fileURL: copied.fileURL,
            isBuiltIn: false,
            displayName: cleanedDisplayName(for: copied.fileURL)
        )
    }

    public func selectWallpaper(_ item: WallpaperItem, forThemeID themeID: String) throws {
        let snapshot = loadSnapshot()
        guard snapshot.theme(for: themeID) != nil else {
            throw ThemeCatalogError.themeNotFound(themeID)
        }
        var store = loadUserStore()
        var shelf = store.shelves[themeID] ?? ThemeShelfRecord()
        shelf.selected = item.isBuiltIn ? "default" : item.relativePath
        store.shelves[themeID] = shelf
        try saveUserStore(store)
    }

    public func removeWallpaper(_ item: WallpaperItem, fromThemeID themeID: String) throws {
        if item.isBuiltIn {
            throw ThemeCatalogError.cannotDeleteBuiltInWallpaper(item.displayName)
        }
        let snapshot = loadSnapshot()
        guard let theme = snapshot.theme(for: themeID) else {
            throw ThemeCatalogError.themeNotFound(themeID)
        }

        var store = loadUserStore()
        let currentItems = snapshot.wallpapers(for: themeID)
        if theme.isCustom && currentItems.count <= 1 {
            throw ThemeCatalogError.cannotDeleteLastCustomWallpaper(themeID)
        }

        var shelf = store.shelves[themeID] ?? ThemeShelfRecord()
        shelf.wallpapers.removeAll { $0 == item.relativePath }

        if theme.isCustom, let idx = store.customThemes.firstIndex(where: { $0.id == themeID }) {
            if store.customThemes[idx].wallpaper == item.relativePath {
                store.customThemes[idx].wallpaper = shelf.wallpapers.first
            }
        }

        if shelf.selected == item.relativePath {
            if !theme.isCustom {
                shelf.selected = "default"
            } else {
                shelf.selected = shelf.wallpapers.first ?? store.customThemes.first(where: { $0.id == themeID })?.wallpaper
            }
        }

        store.shelves[themeID] = shelf
        try saveUserStore(store)
        removeIfUnreferenced(relativePath: item.relativePath, in: store)
    }

    public func uniqueCustomThemeID(forName name: String) -> String {
        let snapshot = loadSnapshot()
        let existingIDs = Set(snapshot.allThemes.map { $0.id.lowercased() })
        let slug = slugify(name)
        let base = "custom-\(slug.isEmpty ? "theme" : slug)"
        if !existingIDs.contains(base) {
            return base
        }
        var suffix = 2
        while existingIDs.contains("\(base)-\(suffix)") {
            suffix += 1
        }
        return "\(base)-\(suffix)"
    }

    @discardableResult
    public func saveCustomTheme(_ entry: ThemeEntry, sourceImageURL: URL) throws -> ThemeEntry {
        guard Self.isSupportedImageURL(sourceImageURL), fileManager.fileExists(atPath: sourceImageURL.path) else {
            throw ThemeCatalogError.unsupportedImage(sourceImageURL.lastPathComponent)
        }
        let snapshot = loadSnapshot()
        let existingIDs = Set(snapshot.allThemes.map { $0.id.lowercased() })
        let finalID: String
        let normalizedInputID = entry.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedInputID.isEmpty && !existingIDs.contains(normalizedInputID) {
            finalID = normalizedInputID
        } else {
            finalID = uniqueCustomThemeID(forName: entry.name)
        }

        let copied = try copyImageIntoUserWallpapers(sourceURL: sourceImageURL, prefix: finalID)

        let saved = ThemeEntry(
            id: finalID,
            family: finalID,
            name: entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Custom Theme" : entry.name.trimmingCharacters(in: .whitespacesAndNewlines),
            mode: entry.mode,
            accent: entry.accent,
            bgDim: entry.bgDim,
            bg: entry.bg,
            bg1: entry.bg1,
            bg2: entry.bg2,
            bg3: entry.bg3,
            fg: entry.fg,
            grey: entry.grey,
            grey2: entry.grey2,
            red: entry.red,
            orange: entry.orange,
            yellow: entry.yellow,
            green: entry.green,
            aqua: entry.aqua,
            blue: entry.blue,
            purple: entry.purple,
            selectionBg: entry.selectionBg,
            ansi: entry.ansi,
            ghostty: nil,
            bat: entry.bat ?? "ansi",
            yazi: entry.yazi ?? "",
            nvimColorscheme: entry.nvimColorscheme ?? (entry.mode == .dark ? "habamax" : "lunaperche"),
            nvimPre: entry.nvimPre ?? "",
            vimColorscheme: entry.vimColorscheme ?? (entry.mode == .dark ? "habamax" : "lunaperche"),
            vimPre: entry.vimPre ?? "",
            vimPlugin: entry.vimPlugin ?? "",
            wallpaper: copied.relativePath,
            custom: true
        )

        var store = loadUserStore()
        store.customThemes.append(saved)
        store.shelves[finalID] = ThemeShelfRecord(selected: copied.relativePath, wallpapers: [copied.relativePath])
        try saveUserStore(store)
        return saved
    }

    @discardableResult
    public func deleteCustomTheme(id: String) throws -> Bool {
        let snapshot = loadSnapshot()
        if snapshot.builtInThemes.contains(where: { $0.id == id }) {
            throw ThemeCatalogError.cannotDeleteBuiltInTheme(id)
        }
        var store = loadUserStore()
        guard let idx = store.customThemes.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let removedTheme = store.customThemes.remove(at: idx)
        let removedShelf = store.shelves.removeValue(forKey: id)
        try saveUserStore(store)

        var candidateFiles = Set<String>()
        if let wp = removedTheme.wallpaper {
            candidateFiles.insert(wp)
        }
        if let shelfFiles = removedShelf?.wallpapers {
            candidateFiles.formUnion(shelfFiles)
        }
        for rel in candidateFiles {
            removeIfUnreferenced(relativePath: rel, in: store)
        }
        return true
    }

    // MARK: - Helpers

    private func loadBuiltInThemes() -> [ThemeEntry] {
        guard let data = try? Data(contentsOf: paths.palettesManifestURL),
              let manifest = try? JSONDecoder().decode(BuiltInPaletteManifest.self, from: data) else {
            return []
        }
        return manifest.themes.map { entry in
            var copy = entry
            copy.custom = false
            return copy
        }
    }

    private func loadUserStore() -> UserThemesStoreFile {
        guard let data = try? Data(contentsOf: paths.userThemesStoreURL),
              let decoded = try? JSONDecoder().decode(UserThemesStoreFile.self, from: data) else {
            return UserThemesStoreFile()
        }
        return decoded
    }

    private func saveUserStore(_ store: UserThemesStoreFile) throws {
        try fileManager.createDirectory(at: paths.userThemesDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(store)
        data.append(0x0A)
        try data.write(to: paths.userThemesStoreURL, options: [.atomic])
    }

    private func readActiveThemeID(validIDs: Set<String>) -> String {
        if let raw = try? String(contentsOf: paths.activeThemeStateURL, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if validIDs.contains(trimmed) {
                return trimmed
            }
        }
        if validIDs.contains(Self.canonicalDefaultThemeID) {
            return Self.canonicalDefaultThemeID
        }
        return validIDs.sorted().first ?? Self.canonicalDefaultThemeID
    }

    private func resolveBuiltInWallpaperURL(for theme: ThemeEntry) -> URL? {
        if let raw = theme.wallpaper?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let candidate = raw.hasPrefix("/")
                ? URL(fileURLWithPath: raw)
                : paths.builtInThemesDirectory.appendingPathComponent(raw)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        for ext in ["jpg", "jpeg", "png", "heic", "webp"] {
            let candidate = paths.builtInThemesDirectory
                .appendingPathComponent("wallpapers", isDirectory: true)
                .appendingPathComponent("\(theme.id).\(ext)")
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private func resolveUserWallpaperURL(relativePath: String) -> URL? {
        let candidate = relativePath.hasPrefix("/")
            ? URL(fileURLWithPath: relativePath)
            : paths.userThemesDirectory.appendingPathComponent(relativePath)
        return fileManager.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private func copyImageIntoUserWallpapers(sourceURL: URL, prefix: String) throws -> (relativePath: String, fileURL: URL) {
        try fileManager.createDirectory(at: paths.userWallpapersDirectory, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.lowercased()
        let baseSlug = slugify(sourceURL.deletingPathExtension().lastPathComponent)
        let shortID = String(UUID().uuidString.prefix(8)).lowercased()
        let filename = "\(slugify(prefix))-\(baseSlug.isEmpty ? "wallpaper" : baseSlug)-\(shortID).\(ext)"
        let destURL = paths.userWallpapersDirectory.appendingPathComponent(filename, isDirectory: false)
        try fileManager.copyItem(at: sourceURL, to: destURL)
        return ("wallpapers/\(filename)", destURL)
    }

    private func removeIfUnreferenced(relativePath: String, in store: UserThemesStoreFile) {
        guard !relativePath.hasPrefix("/") else { return }
        let stillReferencedByTheme = store.customThemes.contains { $0.wallpaper == relativePath }
        let stillReferencedByShelf = store.shelves.values.contains { shelf in
            shelf.selected == relativePath || shelf.wallpapers.contains(relativePath)
        }
        guard !stillReferencedByTheme && !stillReferencedByShelf else { return }
        let target = paths.userThemesDirectory.appendingPathComponent(relativePath)
        try? fileManager.removeItem(at: target)
    }

    private func cleanedDisplayName(for url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let parts = stem.split(separator: "-")
        let stripped: String
        if parts.count >= 3, parts.last?.count == 8 {
            stripped = parts.dropFirst().dropLast().joined(separator: " ")
        } else {
            stripped = stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        }
        let words = stripped.split(whereSeparator: \.isWhitespace).map { word in
            word.prefix(1).uppercased() + word.dropFirst()
        }
        return words.isEmpty ? url.lastPathComponent : words.joined(separator: " ")
    }

    private func slugify(_ raw: String) -> String {
        let lowered = raw.lowercased()
        var out = ""
        var prevDash = false
        for ch in lowered {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                out.append(ch)
                prevDash = false
            } else if !prevDash && !out.isEmpty {
                out.append("-")
                prevDash = true
            }
        }
        while out.hasSuffix("-") {
            out.removeLast()
        }
        return String(out.prefix(36))
    }
}
