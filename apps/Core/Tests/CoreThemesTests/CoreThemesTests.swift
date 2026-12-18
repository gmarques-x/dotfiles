import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CoreThemes

@Suite("CoreThemes — Paths, Catalog Store, Shelf Drop Import, Extractor & Runner")
struct CoreThemesTests {
    // MARK: - Helpers

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-themes-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSyntheticCGImage(
        width: Int = 64,
        height: Int = 48,
        pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) throws -> CGImage {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = pixel(x, y)
                let idx = (y * width + x) * 4
                data[idx] = r
                data[idx + 1] = g
                data[idx + 2] = b
                data[idx + 3] = a
            }
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = try #require(CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        return try #require(ctx.makeImage())
    }

    private func writePNG(to url: URL, color: (UInt8, UInt8, UInt8)) throws {
        let img = try makeSyntheticCGImage(width: 16, height: 12) { _, _ in (color.0, color.1, color.2, 255) }
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest) == true)
    }

    private func makeFixtureRepo(in root: URL) throws -> DotfilesPaths {
        let repo = root.appendingPathComponent("dotfiles", isDirectory: true)
        let themesDir = repo.appendingPathComponent("themes", isDirectory: true)
        let wallDir = themesDir.appendingPathComponent("wallpapers", isDirectory: true)
        let binDir = repo.appendingPathComponent("bin", isDirectory: true)
        let userDir = root.appendingPathComponent("xdg-data/dotfiles/themes", isDirectory: true)
        let stateFile = root.appendingPathComponent("xdg-state/dotfiles/theme", isDirectory: false)

        try FileManager.default.createDirectory(at: wallDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)

        try writePNG(to: wallDir.appendingPathComponent("everforest-dark.png"), color: (45, 53, 59))
        try writePNG(to: wallDir.appendingPathComponent("nord-light.png"), color: (236, 239, 244))

        let manifestJSON = """
        {
          "version": 1,
          "default": "everforest-dark",
          "themes": [
            {
              "id": "everforest-dark",
              "family": "everforest",
              "name": "Everforest Dark",
              "mode": "dark",
              "accent": "green",
              "bg_dim": "#232a2e",
              "bg": "#2d353b",
              "bg1": "#343f44",
              "bg2": "#3d484d",
              "bg3": "#475258",
              "fg": "#d3c6aa",
              "grey": "#7a8478",
              "grey2": "#859289",
              "red": "#e67e80",
              "orange": "#e69875",
              "yellow": "#dbbc7f",
              "green": "#a7c080",
              "aqua": "#83c092",
              "blue": "#7fbbb3",
              "purple": "#d699b6",
              "selection_bg": "#543a48",
              "ansi": ["#475258","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa","#7a8478","#e67e80","#a7c080","#dbbc7f","#7fbbb3","#d699b6","#83c092","#d3c6aa"],
              "wallpaper": "wallpapers/everforest-dark.png"
            },
            {
              "id": "nord-light",
              "family": "nord",
              "name": "Nord Light",
              "mode": "light",
              "accent": "blue",
              "bg_dim": "#e5e9f0",
              "bg": "#eceff4",
              "bg1": "#f5f7fa",
              "bg2": "#d8dee9",
              "bg3": "#b8c2d1",
              "fg": "#2e3440",
              "grey": "#57647d",
              "grey2": "#4c566a",
              "red": "#bf616a",
              "orange": "#c06b4e",
              "yellow": "#a67c2e",
              "green": "#5b8045",
              "aqua": "#3b7a85",
              "blue": "#5e81ac",
              "purple": "#8b5e83",
              "selection_bg": "#cbd5e3",
              "ansi": ["#2e3440","#bf616a","#5b8045","#a67c2e","#5e81ac","#8b5e83","#3b7a85","#d8dee9","#616e88","#b54854","#4d7238","#946c22","#4d709c","#7d5075","#2f6973","#eceff4"],
              "wallpaper": "wallpapers/nord-light.png"
            }
          ]
        }
        """
        try manifestJSON.write(to: themesDir.appendingPathComponent("palettes.json"), atomically: true, encoding: .utf8)

        let cliURL = binDir.appendingPathComponent("themes")
        let stubScript = """
        #!/usr/bin/env bash
        echo '{"target":"ghostty","status":"running","detail":"Applying..."}'
        echo '{"target":"ghostty","status":"done","detail":"Updated ghostty"}'
        echo '{"target":"wallpaper","status":"done","detail":"Applied wallpaper"}'
        """
        try stubScript.write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)

        return DotfilesPaths(
            dotfilesDirectory: repo,
            themesCLIURL: cliURL,
            userThemesDirectory: userDir,
            activeThemeStateURL: stateFile
        )
    }

    // MARK: - Path Resolution

    @Test("DotfilesPaths.resolve follows ~/.local/bin/themes symlink when DOTFILES and PATH are absent")
    func resolvesDotfilesViaLocalBinSymlink() throws {
        let root = try makeTempDir("paths")
        defer { try? FileManager.default.removeItem(at: root) }

        let fixture = try makeFixtureRepo(in: root)
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        let localBin = fakeHome.appendingPathComponent(".local/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: localBin, withIntermediateDirectories: true)
        let symlink = localBin.appendingPathComponent("themes")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: fixture.themesCLIURL)

        let resolved = DotfilesPaths.resolve(environment: [:], homeDirectory: fakeHome)
        #expect(resolved.dotfilesDirectory.resolvingSymlinksInPath() == fixture.dotfilesDirectory.resolvingSymlinksInPath())
        #expect(resolved.themesCLIURL.resolvingSymlinksInPath() == fixture.themesCLIURL.resolvingSymlinksInPath())
        #expect(resolved.userThemesDirectory.path.hasSuffix("/.local/share/dotfiles/themes"))
    }

    // MARK: - Catalog Store & Per-Theme Shelves

    @Test("ThemeCatalogStore manages per-theme shelves, survives source deletion, protects defaults, and handles corrupt JSON")
    func catalogStoreShelfLifecycle() throws {
        let root = try makeTempDir("shelf")
        defer { try? FileManager.default.removeItem(at: root) }

        let paths = try makeFixtureRepo(in: root)
        let store = ThemeCatalogStore(paths: paths)

        // Corrupt user-themes.json degrades gracefully
        try FileManager.default.createDirectory(at: paths.userThemesDirectory, withIntermediateDirectories: true)
        try "{corrupt".write(to: paths.userThemesStoreURL, atomically: true, encoding: .utf8)
        let initial = store.loadSnapshot()
        #expect(initial.builtInThemes.count == 2)
        #expect(initial.activeThemeID == "everforest-dark")
        #expect(initial.wallpapers(for: "everforest-dark").count == 1)
        #expect(initial.wallpapers(for: "everforest-dark").first?.isBuiltIn == true)

        // Non-image file is rejected
        let txtFile = root.appendingPathComponent("notes.txt")
        try "not an image".write(to: txtFile, atomically: true, encoding: .utf8)
        #expect(ThemeCatalogStore.isSupportedImageURL(txtFile) == false)
        #expect(throws: ThemeCatalogError.self) {
            try store.addWallpaper(from: txtFile, toThemeID: "everforest-dark")
        }

        // Valid dropped image is copied into user store and survives source deletion
        let droppedSource = root.appendingPathComponent("alpine_peak.png")
        try writePNG(to: droppedSource, color: (30, 80, 90))
        let added = try store.addWallpaper(from: droppedSource, toThemeID: "everforest-dark")
        try FileManager.default.removeItem(at: droppedSource)

        #expect(added.isBuiltIn == false)
        #expect(FileManager.default.fileExists(atPath: added.fileURL.path))

        let afterAdd = store.loadSnapshot()
        #expect(afterAdd.wallpapers(for: "everforest-dark").count == 2)
        #expect(afterAdd.selectedWallpaper(for: "everforest-dark")?.id == added.id)

        // Built-in default wallpaper cannot be removed
        let builtInDefault = try #require(afterAdd.wallpapers(for: "everforest-dark").first)
        #expect(throws: ThemeCatalogError.cannotDeleteBuiltInWallpaper(builtInDefault.displayName)) {
            try store.removeWallpaper(builtInDefault, fromThemeID: "everforest-dark")
        }

        // Removing selected user wallpaper falls back to built-in default and deletes unreferenced file
        try store.removeWallpaper(added, fromThemeID: "everforest-dark")
        let afterRemove = store.loadSnapshot()
        #expect(afterRemove.wallpapers(for: "everforest-dark").count == 1)
        #expect(afterRemove.selectedWallpaper(for: "everforest-dark")?.isBuiltIn == true)
        #expect(FileManager.default.fileExists(atPath: added.fileURL.path) == false)
    }

    @Test("ThemeCatalogStore saves custom themes with collision-safe IDs and cleans up files on delete")
    func customThemeSaveAndDelete() throws {
        let root = try makeTempDir("custom")
        defer { try? FileManager.default.removeItem(at: root) }

        let paths = try makeFixtureRepo(in: root)
        let store = ThemeCatalogStore(paths: paths)

        let sourceImg = root.appendingPathComponent("ocean_sunset.png")
        try writePNG(to: sourceImg, color: (24, 62, 88))

        let generatedID = store.uniqueCustomThemeID(forName: "Everforest Dark")
        #expect(generatedID == "custom-everforest-dark")

        let extracted = try WallpaperPaletteExtractor.extract(
            fromImageURL: sourceImg,
            name: "Ocean Sunset",
            id: "everforest-dark", // deliberate collision attempt with built-in
            mode: .dark
        )
        let saved = try store.saveCustomTheme(extracted.entry, sourceImageURL: sourceImg)
        #expect(saved.id != "everforest-dark")
        #expect(saved.id.hasPrefix("custom-"))
        #expect(saved.isCustom == true)

        let snap = store.loadSnapshot()
        #expect(snap.customThemes.count == 1)
        #expect(snap.wallpapers(for: saved.id).count == 1)
        let savedWallpaperURL = try #require(snap.wallpapers(for: saved.id).first?.fileURL)
        #expect(FileManager.default.fileExists(atPath: savedWallpaperURL.path))

        // Built-in theme cannot be deleted
        #expect(throws: ThemeCatalogError.cannotDeleteBuiltInTheme("everforest-dark")) {
            try store.deleteCustomTheme(id: "everforest-dark")
        }

        // Deleting custom theme removes its entry and unreferenced wallpaper
        let deleted = try store.deleteCustomTheme(id: saved.id)
        #expect(deleted == true)
        #expect(store.loadSnapshot().customThemes.isEmpty)
        #expect(FileManager.default.fileExists(atPath: savedWallpaperURL.path) == false)
    }

    // MARK: - OKLCH Palette Extraction & WCAG Contrast Floors

    @Test("WallpaperPaletteExtractor produces deterministic, WCAG-compliant dark and light palettes")
    func extractorMeetsContrastAndDeterminism() throws {
        let img = try makeSyntheticCGImage(width: 64, height: 48) { x, y in
            if y < 24 {
                return (UInt8(24 + x / 2), UInt8(44 + y), UInt8(58 + x / 2), 255)
            } else {
                return (UInt8(180 + x), UInt8(110 + y), UInt8(60), 255)
            }
        }

        let darkA = WallpaperPaletteExtractor.extract(from: img, name: "Canyon", id: "custom-canyon", mode: .dark)
        let darkB = WallpaperPaletteExtractor.extract(from: img, name: "Canyon", id: "custom-canyon", mode: .dark)
        #expect(darkA == darkB)

        let light = WallpaperPaletteExtractor.extract(
            from: img,
            name: "Canyon Light",
            id: "custom-canyon-light",
            mode: .light,
            accentOverride: .purple
        )
        #expect(light.entry.accent == "purple")

        let hexPattern = /^#[0-9a-f]{6}$/
        for result in [darkA, light] {
            let e = result.entry
            #expect(e.ansi.count == 16)
            for hex in [e.bgDim, e.bg, e.bg1, e.bg2, e.bg3, e.fg, e.grey, e.grey2, e.red, e.orange, e.yellow, e.green, e.aqua, e.blue, e.purple, e.selectionBg] + e.ansi {
                #expect(hex.wholeMatch(of: hexPattern) != nil, "Invalid hex: \(hex)")
            }
            #expect(WallpaperPaletteExtractor.contrastRatio(hexA: e.fg, hexB: e.bg) >= 7.0)
            #expect(WallpaperPaletteExtractor.contrastRatio(hexA: e.grey2, hexB: e.bg) >= 4.5)
            #expect(WallpaperPaletteExtractor.contrastRatio(hexA: e.grey, hexB: e.bg) >= 3.2)
            for semantic in e.semanticSwatches {
                #expect(WallpaperPaletteExtractor.contrastRatio(hexA: semantic, hexB: e.bg) >= 4.5)
            }
        }

        #expect(WallpaperPaletteExtractor.cleanedThemeName(from: URL(fileURLWithPath: "/tmp/mountain_sunset-4k.jpg")) == "Mountain Sunset 4k")
    }

    @Test("WallpaperPaletteExtractor handles pure black, pure white, flat grey, and transparent images safely")
    func extractorHandlesDegenerateImages() throws {
        let fixtures: [(String, (Int, Int) -> (UInt8, UInt8, UInt8, UInt8))] = [
            ("black", { _, _ in (0, 0, 0, 255) }),
            ("white", { _, _ in (255, 255, 255, 255) }),
            ("grey", { _, _ in (128, 128, 128, 255) }),
            ("transparent", { _, _ in (0, 0, 0, 0) })
        ]
        for (label, pixel) in fixtures {
            let img = try makeSyntheticCGImage(width: 24, height: 16, pixel: pixel)
            for mode in ThemeMode.allCases {
                let res = WallpaperPaletteExtractor.extract(from: img, name: label, id: "custom-\(label)", mode: mode)
                #expect(res.entry.ansi.count == 16)
                #expect(WallpaperPaletteExtractor.contrastRatio(hexA: res.entry.fg, hexB: res.entry.bg) >= 7.0)
                for s in res.entry.semanticSwatches {
                    #expect(WallpaperPaletteExtractor.contrastRatio(hexA: s, hexB: res.entry.bg) >= 4.5)
                }
            }
        }
    }

    // MARK: - ThemeApplyRunner

    @Test("ThemeApplyRunner streams JSON events from bin/themes CLI")
    func applyRunnerStreamsJSONEvents() async throws {
        let root = try makeTempDir("runner")
        defer { try? FileManager.default.removeItem(at: root) }

        let paths = try makeFixtureRepo(in: root)
        let runner = ThemeApplyRunner(paths: paths)
        let collector = EventCollector()

        let code = await runner.apply(themeID: "everforest-dark") { event in
            Task { await collector.append(event) }
        }
        // Small settle for detached collector tasks
        try await Task.sleep(for: .milliseconds(50))
        let events = await collector.events

        #expect(code == 0)
        #expect(events.count == 3)
        #expect(events.contains(where: { $0.target == "ghostty" && $0.status == "done" }))
        #expect(events.contains(where: { $0.target == "wallpaper" && $0.status == "done" }))
    }
}

private actor EventCollector {
    var events: [ThemeApplyEvent] = []
    func append(_ event: ThemeApplyEvent) {
        events.append(event)
    }
}
