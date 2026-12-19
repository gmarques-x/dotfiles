import AppKit
import CoreThemes
import DotfilesUI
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

public struct PendingDeleteWallpaper: Equatable, Sendable {
    public let item: WallpaperItem
    public let themeID: String

    public init(item: WallpaperItem, themeID: String) {
        self.item = item
        self.themeID = themeID
    }
}

public struct CreateThemeDraft: Equatable, Sendable {
    public let sourceImageURL: URL
    public var name: String
    public var mode: ThemeMode
    public var accentOverride: ThemeAccent?
    public var extracted: ExtractedWallpaperPalette

    public init(
        sourceImageURL: URL,
        name: String,
        mode: ThemeMode,
        accentOverride: ThemeAccent?,
        extracted: ExtractedWallpaperPalette
    ) {
        self.sourceImageURL = sourceImageURL
        self.name = name
        self.mode = mode
        self.accentOverride = accentOverride
        self.extracted = extracted
    }

    public var activeAccent: ThemeAccent {
        accentOverride ?? extracted.suggestedAccent
    }
}

/// Downsamples and caches wallpaper images off `@MainActor`, publishing a revision counter when new thumbnails arrive.
@MainActor
@Observable
public final class WallpaperThumbnailCache {
    public static let shared = WallpaperThumbnailCache()

    public private(set) var revision: UInt64 = 0

    @ObservationIgnored private let cache = NSCache<NSString, NSImage>()
    @ObservationIgnored private var inFlightTasks: [String: Task<Void, Never>] = [:]

    private init() {
        cache.countLimit = 96
    }

    public func cachedImage(for url: URL, maxPixelSize: Int) -> NSImage? {
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize) as NSString
        return cache.object(forKey: key)
    }

    public func loadImage(for url: URL, maxPixelSize: Int) {
        let keyString = Self.cacheKey(for: url, maxPixelSize: maxPixelSize)
        if cache.object(forKey: keyString as NSString) != nil || inFlightTasks[keyString] != nil {
            return
        }

        let task = Task { @MainActor [weak self] in
            let cgImage: CGImage? = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                    return nil
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value

            guard let self else { return }
            self.inFlightTasks.removeValue(forKey: keyString)
            guard !Task.isCancelled, let cgImage else { return }

            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            self.cache.setObject(image, forKey: keyString as NSString)
            self.revision &+= 1
        }
        inFlightTasks[keyString] = task
    }

    public func evict(url: URL) {
        for size in [120, 360, 640, 960] {
            let key = Self.cacheKey(for: url, maxPixelSize: size)
            inFlightTasks.removeValue(forKey: key)?.cancel()
            cache.removeObject(forKey: key as NSString)
        }
        revision &+= 1
    }

    private static func cacheKey(for url: URL, maxPixelSize: Int) -> String {
        "\(url.path)#\(maxPixelSize)"
    }
}

@MainActor
@Observable
public final class ThemesViewModel {
    public static let orderedTargets: [String] = [
        "ghostty", "rex", "cli", "vscode", "chrome", "antigravity", "thunderbird", "apps", "wallpaper", "macos"
    ]

    public var snapshot: ThemeCatalogSnapshot
    public var filter: ThemeModeFilter = .all {
        didSet {
            syncSelectionToFilter()
        }
    }
    public var selectedThemeID: String
    public var theme: DotfilesThemePalette = .everforestDark

    public var isApplying: Bool = false
    public var applyingLabel: String?
    public var targetStatuses: [String: ThemeApplyEvent] = [:]
    public var statusNotice: ThemesNotice?

    public var createDraft: CreateThemeDraft?
    public var isExtractingDraft: Bool = false
    public var isUpdatingDraft: Bool = false
    public var isSavingDraft: Bool = false
    public var draftErrorMessage: String?
    public private(set) var draftUpdateGeneration: UInt64 = 0
    public private(set) var saveGeneration: UInt64 = 0

    public var pendingDeleteTheme: ThemeEntry?
    public var pendingDeleteWallpaper: PendingDeleteWallpaper?

    // Transient drag/hover UI state kept on @Observable (avoids SwiftUIMacros @State CLT plugin trap on macOS 27+)
    public var targetedSidebarThemeID: String?
    public var isShelfDropTargeted: Bool = false
    public var isCreateDropTargeted: Bool = false

    @ObservationIgnored public let store: ThemeCatalogStore
    @ObservationIgnored public let runner: ThemeApplyRunner
    @ObservationIgnored public var onThemeApplied: (() -> Void)?
    @ObservationIgnored private var activeApplyTask: Task<Void, Never>?
    @ObservationIgnored private var draftUpdateTask: Task<Void, Never>?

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

    public var filteredAllThemes: [ThemeEntry] {
        filteredBuiltInThemes + filteredCustomThemes
    }

    public var selectedTheme: ThemeEntry? {
        snapshot.theme(for: selectedThemeID) ?? filteredAllThemes.first ?? snapshot.allThemes.first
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

    public func syncSelectionToFilter() {
        let visible = filteredAllThemes
        guard !visible.isEmpty else { return }
        if !visible.contains(where: { $0.id == selectedThemeID }) {
            selectedThemeID = visible[0].id
        }
    }

    public func reloadCatalog() {
        let loaded = store.loadSnapshot()
        snapshot = loaded
        if loaded.theme(for: selectedThemeID) == nil {
            selectedThemeID = loaded.activeThemeID
        }
        syncSelectionToFilter()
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
            pendingDeleteWallpaper = nil
            reloadCatalog()
            if wasSelected && themeID == snapshot.activeThemeID {
                applyTheme(id: themeID, onlyTarget: "wallpaper")
            } else {
                statusNotice = ThemesNotice(message: "Removed “\(item.displayName)”.", tone: .info)
            }
        } catch {
            pendingDeleteWallpaper = nil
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
        guard !isExtractingDraft else { return }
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
        draftErrorMessage = nil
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

    public func dismissCreateDraft() {
        draftUpdateTask?.cancel()
        draftUpdateTask = nil
        draftUpdateGeneration &+= 1
        saveGeneration &+= 1
        isUpdatingDraft = false
        isSavingDraft = false
        draftErrorMessage = nil
        createDraft = nil
    }

    public func updateDraftName(_ name: String) {
        guard createDraft != nil else { return }
        createDraft?.name = name
        draftErrorMessage = nil
    }

    public func updateDraft(mode: ThemeMode? = nil, accentOverride: ThemeAccent?? = nil) {
        guard var draft = createDraft else { return }
        if let mode {
            draft.mode = mode
        }
        if let accentOverride {
            draft.accentOverride = accentOverride
        }
        draftErrorMessage = nil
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

    public func updateDraftAsync(mode: ThemeMode? = nil, accentOverride: ThemeAccent?? = nil) {
        guard var draft = createDraft else { return }
        if let mode {
            draft.mode = mode
        }
        if let accentOverride {
            draft.accentOverride = accentOverride
        }
        draftErrorMessage = nil
        createDraft = draft

        draftUpdateTask?.cancel()
        draftUpdateGeneration &+= 1
        let expectedGeneration = draftUpdateGeneration
        isUpdatingDraft = true

        let url = draft.sourceImageURL
        let name = draft.name
        let targetMode = draft.mode
        let targetAccent = draft.accentOverride
        let id = draft.extracted.entry.id

        draftUpdateTask = Task { @MainActor [weak self] in
            let result: Result<ExtractedWallpaperPalette, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    try WallpaperPaletteExtractor.extract(
                        fromImageURL: url,
                        name: name,
                        id: id,
                        mode: targetMode,
                        accentOverride: targetAccent
                    )
                }
            }.value

            guard let self,
                  !Task.isCancelled,
                  self.draftUpdateGeneration == expectedGeneration else {
                return
            }

            self.isUpdatingDraft = false
            switch result {
            case .success(let reExtracted):
                guard var latest = self.createDraft, latest.sourceImageURL == url else { return }
                latest.extracted = reExtracted
                self.createDraft = latest
            case .failure(let err):
                self.draftErrorMessage = err.localizedDescription
            }
        }
    }

    public func saveDraftAndApply() {
        guard let draft = createDraft, !isSavingDraft else { return }
        let finalName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalName.isEmpty else {
            draftErrorMessage = "Enter a theme name before saving."
            return
        }

        draftUpdateTask?.cancel()
        draftUpdateTask = nil
        draftUpdateGeneration &+= 1
        saveGeneration &+= 1
        let expectedSaveGen = saveGeneration
        isUpdatingDraft = false
        isSavingDraft = true
        draftErrorMessage = nil

        let store = self.store
        let sourceURL = draft.sourceImageURL
        let targetMode = draft.mode
        let targetAccent = draft.accentOverride

        Task { @MainActor [weak self] in
            let result: Result<ThemeEntry, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    let uniqueID = store.uniqueCustomThemeID(forName: finalName)
                    let finalExtracted = try WallpaperPaletteExtractor.extract(
                        fromImageURL: sourceURL,
                        name: finalName,
                        id: uniqueID,
                        mode: targetMode,
                        accentOverride: targetAccent
                    )
                    return try store.saveCustomTheme(finalExtracted.entry, sourceImageURL: sourceURL)
                }
            }.value

            guard let self,
                  !Task.isCancelled,
                  self.saveGeneration == expectedSaveGen,
                  self.createDraft != nil else {
                return
            }
            self.isSavingDraft = false

            switch result {
            case .success(let saved):
                self.draftErrorMessage = nil
                self.createDraft = nil
                self.reloadCatalog()
                self.selectedThemeID = saved.id
                self.applyTheme(id: saved.id)
            case .failure(let err):
                self.draftErrorMessage = err.localizedDescription
            }
        }
    }

    public func previewCustomThemeID(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = Self.slugify(trimmed.isEmpty ? "theme" : trimmed)
        let base = "custom-\(slug.isEmpty ? "theme" : slug)"
        let existingIDs = Set(snapshot.allThemes.map { $0.id.lowercased() })
        if !existingIDs.contains(base) {
            return base
        }
        var suffix = 2
        while existingIDs.contains("\(base)-\(suffix)") {
            suffix += 1
        }
        return "\(base)-\(suffix)"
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

    private static func slugify(_ raw: String) -> String {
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
