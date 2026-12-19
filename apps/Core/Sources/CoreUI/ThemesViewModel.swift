import AppKit
import CoreThemes
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

public enum ThemeModeFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case dark
    case light

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "All"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

public struct ThemesNotice: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case info
        case success
        case warning
        case error
    }

    public let message: String
    public let tone: Tone

    public init(message: String, tone: Tone) {
        self.message = message
        self.tone = tone
    }
}

public struct CreateThemeDraft: Equatable, Sendable {
    public let sourceImageURL: URL
    public var name: String
    public var mode: ThemeMode
    public var accentOverride: ThemeAccent?
    public var extracted: ExtractedWallpaperPalette

    public var activeAccent: ThemeAccent {
        accentOverride ?? extracted.suggestedAccent
    }
}

/// Downsamples and caches wallpaper images so grid thumbnails and previews stay crisp and light in memory.
@MainActor
public final class WallpaperThumbnailCache {
    public static let shared = WallpaperThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 96
    }

    public func image(for url: URL, maxPixelSize: Int) -> NSImage? {
        let key = "\(url.path)#\(maxPixelSize)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: key)
        return image
    }

    public func evict(url: URL) {
        for size in [120, 360, 960] {
            cache.removeObject(forKey: "\(url.path)#\(size)" as NSString)
        }
    }
}

@MainActor
@Observable
public final class ThemesViewModel {
    public static let orderedTargets: [String] = [
        "ghostty", "rex", "cli", "vscode", "chrome", "antigravity", "apps", "wallpaper", "macos"
    ]

    public var snapshot: ThemeCatalogSnapshot
    public var filter: ThemeModeFilter = .all
    public var selectedThemeID: String
    public var theme: DotfilesThemePalette = .everforestDark

    public var isApplying: Bool = false
    public var applyingLabel: String?
    public var targetStatuses: [String: ThemeApplyEvent] = [:]
    public var statusNotice: ThemesNotice?

    public var createDraft: CreateThemeDraft?
    public var isExtractingDraft: Bool = false
    public var pendingDeleteTheme: ThemeEntry?

    // Transient drag/hover UI state kept on @Observable (avoids SwiftUIMacros @State CLT plugin trap on macOS 27+)
    public var targetedSidebarThemeID: String?
    public var isShelfDropTargeted: Bool = false
    public var isCreateDropTargeted: Bool = false
    public var hoveredWallpaperID: String?

    @ObservationIgnored public let store: ThemeCatalogStore
    @ObservationIgnored public let runner: ThemeApplyRunner
    @ObservationIgnored public var onThemeApplied: (() -> Void)?
    @ObservationIgnored private var activeApplyTask: Task<Void, Never>?

    public init(
        store: ThemeCatalogStore = ThemeCatalogStore(),
        runner: ThemeApplyRunner? = nil,
        initialPalette: DotfilesThemePalette = .everforestDark
    ) {
        self.store = store
        self.runner = runner ?? ThemeApplyRunner(paths: store.paths)
        self.theme = initialPalette
        let loaded = store.loadSnapshot()
        self.snapshot = loaded
        self.selectedThemeID = loaded.activeThemeID
    }

    public var filteredBuiltInThemes: [ThemeEntry] {
        filterThemes(snapshot.builtInThemes)
    }

    public var filteredCustomThemes: [ThemeEntry] {
        filterThemes(snapshot.customThemes)
    }

    public var selectedTheme: ThemeEntry? {
        snapshot.theme(for: selectedThemeID) ?? snapshot.allThemes.first
    }

    public var selectedThemeWallpapers: [WallpaperItem] {
        guard let current = selectedTheme else { return [] }
        return snapshot.wallpapers(for: current.id)
    }

    public var selectedThemeActiveWallpaper: WallpaperItem? {
        guard let current = selectedTheme else { return nil }
        return snapshot.selectedWallpaper(for: current.id)
    }

    public var isSelectedThemeActive: Bool {
        selectedTheme?.id == snapshot.activeThemeID
    }

    public func reloadCatalog() {
        let loaded = store.loadSnapshot()
        snapshot = loaded
        if loaded.theme(for: selectedThemeID) == nil {
            selectedThemeID = loaded.activeThemeID
        }
    }

    public func applyTheme(id themeID: String, onlyTarget: String? = nil) {
        guard let entry = snapshot.theme(for: themeID) else { return }
        activeApplyTask?.cancel()
        isApplying = true
        applyingLabel = onlyTarget == "wallpaper"
            ? "Applying wallpaper for \(entry.name)…"
            : "Applying \(entry.name)…"
        statusNotice = nil

        if onlyTarget == nil {
            targetStatuses = [:]
        } else if let onlyTarget {
            targetStatuses[onlyTarget] = ThemeApplyEvent(target: onlyTarget, status: "running", detail: "Applying…")
        }

        let runner = self.runner
        let handleEvent: @Sendable (ThemeApplyEvent) -> Void = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.targetStatuses[event.target] = event
            }
        }
        activeApplyTask = Task { @MainActor [weak self] in
            let code = await runner.apply(themeID: themeID, onlyTarget: onlyTarget, onEvent: handleEvent)
            guard let self, !Task.isCancelled else { return }
            self.isApplying = false
            self.applyingLabel = nil
            self.reloadCatalog()
            self.onThemeApplied?()

            if code == 0 {
                let hasWarn = self.targetStatuses.values.contains { $0.status == "warn" }
                if onlyTarget == "wallpaper" {
                    self.statusNotice = ThemesNotice(
                        message: hasWarn ? "Wallpaper updated with a warning." : "Wallpaper applied across all Spaces & Displays.",
                        tone: hasWarn ? .warning : .success
                    )
                } else {
                    self.statusNotice = ThemesNotice(
                        message: hasWarn ? "Applied \(entry.name) (some targets reported warnings)." : "Applied \(entry.name).",
                        tone: hasWarn ? .warning : .success
                    )
                }
            } else {
                self.statusNotice = ThemesNotice(
                    message: "Failed to apply \(entry.name) (exit \(code)).",
                    tone: .error
                )
            }
        }
    }

    public func selectWallpaper(_ item: WallpaperItem, forThemeID themeID: String) {
        do {
            try store.selectWallpaper(item, forThemeID: themeID)
            reloadCatalog()
            if themeID == snapshot.activeThemeID {
                applyTheme(id: themeID, onlyTarget: "wallpaper")
            } else if let entry = snapshot.theme(for: themeID) {
                statusNotice = ThemesNotice(
                    message: "Selected “\(item.displayName)” for \(entry.name). Click Apply Theme to switch.",
                    tone: .info
                )
            }
        } catch {
            statusNotice = ThemesNotice(message: error.localizedDescription, tone: .error)
        }
    }

    public func removeWallpaper(_ item: WallpaperItem, fromThemeID themeID: String) {
        let wasSelected = snapshot.selectedWallpaper(for: themeID)?.id == item.id
        do {
            try store.removeWallpaper(item, fromThemeID: themeID)
            WallpaperThumbnailCache.shared.evict(url: item.fileURL)
            reloadCatalog()
            if wasSelected && themeID == snapshot.activeThemeID {
                applyTheme(id: themeID, onlyTarget: "wallpaper")
            } else {
                statusNotice = ThemesNotice(message: "Removed “\(item.displayName)”.", tone: .info)
            }
        } catch {
            statusNotice = ThemesNotice(message: error.localizedDescription, tone: .error)
        }
    }

    public func importWallpapers(_ urls: [URL], intoThemeID themeID: String) {
        let validURLs = urls.filter { ThemeCatalogStore.isSupportedImageURL($0) }
        guard !validURLs.isEmpty else {
            let name = urls.first?.lastPathComponent ?? "Dropped item"
            statusNotice = ThemesNotice(
                message: "“\(name)” is not a supported image (use JPG, PNG, HEIC, WebP, or TIFF).",
                tone: .error
            )
            return
        }

        do {
            var lastAdded: WallpaperItem?
            for url in validURLs {
                lastAdded = try store.addWallpaper(from: url, toThemeID: themeID)
            }
            reloadCatalog()
            selectedThemeID = themeID
            if themeID == snapshot.activeThemeID {
                applyTheme(id: themeID, onlyTarget: "wallpaper")
            } else if let entry = snapshot.theme(for: themeID), let added = lastAdded {
                statusNotice = ThemesNotice(
                    message: "Added “\(added.displayName)” to \(entry.name) — click Apply Theme to switch.",
                    tone: .info
                )
            }
        } catch {
            statusNotice = ThemesNotice(message: error.localizedDescription, tone: .error)
        }
    }

    public func beginCreateTheme(fromImageURL url: URL) {
        guard ThemeCatalogStore.isSupportedImageURL(url) else {
            statusNotice = ThemesNotice(
                message: "“\(url.lastPathComponent)” is not a supported image file.",
                tone: .error
            )
            return
        }

        let initialName = WallpaperPaletteExtractor.cleanedThemeName(from: url)
        let initialMode: ThemeMode = theme.isDark ? .dark : .light
        let draftID = store.uniqueCustomThemeID(forName: initialName)
        isExtractingDraft = true
        statusNotice = nil

        Task { @MainActor [weak self] in
            let result: Result<ExtractedWallpaperPalette, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    try WallpaperPaletteExtractor.extract(
                        fromImageURL: url,
                        name: initialName,
                        id: draftID,
                        mode: initialMode,
                        accentOverride: nil
                    )
                }
            }.value

            guard let self else { return }
            self.isExtractingDraft = false
            switch result {
            case .success(let extracted):
                self.createDraft = CreateThemeDraft(
                    sourceImageURL: url,
                    name: initialName,
                    mode: initialMode,
                    accentOverride: nil,
                    extracted: extracted
                )
            case .failure(let err):
                self.statusNotice = ThemesNotice(message: err.localizedDescription, tone: .error)
            }
        }
    }

    public func updateDraft(mode: ThemeMode? = nil, accentOverride: ThemeAccent?? = nil) {
        guard var draft = createDraft else { return }
        if let mode {
            draft.mode = mode
        }
        if let accentOverride {
            draft.accentOverride = accentOverride
        }
        let url = draft.sourceImageURL
        let name = draft.name
        let targetMode = draft.mode
        let targetAccent = draft.accentOverride
        let id = draft.extracted.entry.id

        if let reExtracted = try? WallpaperPaletteExtractor.extract(
            fromImageURL: url,
            name: name,
            id: id,
            mode: targetMode,
            accentOverride: targetAccent
        ) {
            draft.extracted = reExtracted
            createDraft = draft
        }
    }

    public func saveDraftAndApply() {
        guard let draft = createDraft else { return }
        let finalName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = finalName.isEmpty ? "Custom Theme" : finalName
        let uniqueID = store.uniqueCustomThemeID(forName: safeName)

        do {
            let finalExtracted = try WallpaperPaletteExtractor.extract(
                fromImageURL: draft.sourceImageURL,
                name: safeName,
                id: uniqueID,
                mode: draft.mode,
                accentOverride: draft.accentOverride
            )
            let saved = try store.saveCustomTheme(finalExtracted.entry, sourceImageURL: draft.sourceImageURL)
            createDraft = nil
            reloadCatalog()
            selectedThemeID = saved.id
            applyTheme(id: saved.id)
        } catch {
            statusNotice = ThemesNotice(message: error.localizedDescription, tone: .error)
        }
    }

    public func deleteCustomTheme(_ entry: ThemeEntry) {
        let wasActive = (entry.id == snapshot.activeThemeID)
        do {
            _ = try store.deleteCustomTheme(id: entry.id)
            pendingDeleteTheme = nil
            reloadCatalog()
            if wasActive {
                selectedThemeID = ThemeCatalogStore.canonicalDefaultThemeID
                applyTheme(id: ThemeCatalogStore.canonicalDefaultThemeID)
            } else {
                statusNotice = ThemesNotice(message: "Deleted custom theme “\(entry.name)”.", tone: .info)
            }
        } catch {
            statusNotice = ThemesNotice(message: error.localizedDescription, tone: .error)
        }
    }

    public func pickImageFiles(allowMultiple: Bool, title: String, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = allowMultiple
        panel.allowedContentTypes = [.jpeg, .png, .heic, .webP, .tiff]
        if panel.runModal() == .OK {
            completion(panel.urls)
        }
    }

    public static func extractDroppedFileURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else {
            Task { @MainActor in completion([]) }
            return
        }

        let collector = DroppedURLCollector()
        let group = DispatchGroup()
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data,
                   let str = String(data: data, encoding: .utf8),
                   let url = URL(string: str) {
                    Task { await collector.append(url) }
                } else if let url = item as? URL {
                    Task { await collector.append(url) }
                } else if let nsURL = item as? NSURL, let url = nsURL as URL? {
                    Task { await collector.append(url) }
                }
            }
        }
        group.notify(queue: .main) {
            Task { @MainActor in
                let urls = await collector.urls
                completion(urls)
            }
        }
    }

    public static func color(fromHex hex: String) -> Color {
        guard let c = DotfilesThemePalette.rgbComponents(fromHex: hex) else {
            return .gray
        }
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1.0)
    }

    private func filterThemes(_ list: [ThemeEntry]) -> [ThemeEntry] {
        switch filter {
        case .all: return list
        case .dark: return list.filter { $0.mode == .dark }
        case .light: return list.filter { $0.mode == .light }
        }
    }
}

private actor DroppedURLCollector {
    var urls: [URL] = []
    func append(_ url: URL) {
        urls.append(url)
    }
}
