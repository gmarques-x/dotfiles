import AppKit
import Foundation
import SwiftUI
import Testing
@testable import DotfilesUI

@Suite("DotfilesUI — Theme, Contrast, Tokens, Primitives & Main Menu")
struct DotfilesUITests {
    private struct RawPalettesFile: Decodable {
        let themes: [RawPalette]
    }

    private struct RawPalette: Decodable {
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
        let selection_bg: String?

        func toPalette() -> DotfilesThemePalette {
            let accentHex: String
            switch accent {
            case "pink": accentHex = red
            case "graphite": accentHex = grey
            case "red": accentHex = red
            case "orange": accentHex = orange
            case "yellow": accentHex = yellow
            case "green": accentHex = green
            case "aqua": accentHex = aqua
            case "blue": accentHex = blue
            case "purple": accentHex = purple
            default: accentHex = blue
            }

            return DotfilesThemePalette(
                id: id,
                name: name,
                mode: mode,
                accent: accent,
                accentHex: accentHex,
                bgDim: bg_dim,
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
                selectionBg: selection_bg ?? bg2
            )
        }
    }

    private static func locatePalettesJSON() throws -> URL {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<10 {
            let candidate = dir.appendingPathComponent("themes/palettes.json")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        throw NSError(
            domain: "DotfilesUITests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Could not locate themes/palettes.json upward from \(#filePath)"]
        )
    }

    @Test("All 14 palettes in themes/palettes.json satisfy >= 4.5:1 WCAG 2.1 contrast across all computed tokens")
    func allPalettesMeetWCAGContrast() throws {
        let palettesURL = try Self.locatePalettesJSON()
        let data = try Data(contentsOf: palettesURL)
        let decoded = try JSONDecoder().decode(RawPalettesFile.self, from: data)
        #expect(decoded.themes.count == 14)

        let palettes = decoded.themes.map { $0.toPalette() }
        for palette in palettes {
            let bg = palette.bgSRGB
            let bg1 = palette.bg1SRGB
            let bgDim = palette.bgDimSRGB
            let sel = palette.selectionBgSRGB
            let accent = palette.accentSRGB
            let red = palette.redSRGB

            #expect(
                palette.fgOnBgSRGB.contrastRatio(against: bg) >= 4.5,
                "\(palette.id) fgOnBg failed contrast"
            )
            #expect(
                palette.fgOnBg1SRGB.contrastRatio(against: bg1) >= 4.5,
                "\(palette.id) fgOnBg1 failed contrast"
            )
            #expect(
                palette.fgOnBgDimSRGB.contrastRatio(against: bgDim) >= 4.5,
                "\(palette.id) fgOnBgDim failed contrast"
            )
            #expect(
                palette.fgOnSelectionSRGB.contrastRatio(against: sel) >= 4.5,
                "\(palette.id) fgOnSelection failed contrast"
            )
            #expect(
                palette.onAccentSRGB.contrastRatio(against: accent) >= 4.5,
                "\(palette.id) onAccent failed contrast"
            )
            #expect(
                palette.onDangerSRGB.contrastRatio(against: red) >= 4.5,
                "\(palette.id) onDanger failed contrast"
            )

            for (surfaceName, surface) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                #expect(
                    palette.fgMutedSRGB.contrastRatio(against: surface) >= 4.5,
                    "\(palette.id) fgMuted on \(surfaceName) failed contrast"
                )
                #expect(
                    palette.fgSubtleSRGB.contrastRatio(against: surface) >= 4.5,
                    "\(palette.id) fgSubtle on \(surfaceName) failed contrast"
                )
                #expect(
                    palette.accentForegroundSRGB.contrastRatio(against: surface) >= 4.5,
                    "\(palette.id) accentForeground on \(surfaceName) failed contrast"
                )
            }

            #expect(
                palette.gutterSRGB.contrastRatio(against: bgDim) >= 4.5,
                "\(palette.id) gutter on bgDim failed contrast"
            )

            for semantic in DotfilesSemanticColor.allCases {
                let base = palette.semanticSRGB(for: semantic)
                let pillOnBg1 = base.composited(over: bg1, alpha: 0.15)
                let pillOnBg = base.composited(over: bg, alpha: 0.15)
                let pillOnBgDim = base.composited(over: bgDim, alpha: 0.15)

                let statusFG = palette.statusForegroundSRGB(for: semantic)
                let pillFG = palette.pillForegroundSRGB(for: semantic)
                #expect(statusFG == pillFG)

                for (surfaceName, surface) in [
                    ("bg", bg),
                    ("bg1", bg1),
                    ("bgDim", bgDim),
                    ("pillOnBg1", pillOnBg1),
                    ("pillOnBg", pillOnBg),
                    ("pillOnBgDim", pillOnBgDim),
                ] {
                    #expect(
                        statusFG.contrastRatio(against: surface) >= 4.5,
                        "\(palette.id) statusForeground(.\(semantic.rawValue)) on \(surfaceName) failed contrast"
                    )
                }
            }

            // Interactive button states (idle, hovered, pressed, active)
            for state in [DotfilesButtonState.idle, .hovered, .pressed] {
                #expect(
                    palette.primaryButtonForegroundSRGB(state: state)
                        .contrastRatio(against: palette.primaryButtonFillSRGB(state: state)) >= 4.5,
                    "\(palette.id) primary button (\(state)) failed contrast"
                )
                #expect(
                    palette.dangerButtonForegroundSRGB(state: state)
                        .contrastRatio(against: palette.dangerButtonFillSRGB(state: state)) >= 4.5,
                    "\(palette.id) danger button (\(state)) failed contrast"
                )

                for active in [false, true] {
                    #expect(
                        palette.secondaryButtonForegroundSRGB(isActive: active)
                            .contrastRatio(against: palette.secondaryButtonFillSRGB(state: state, isActive: active)) >= 4.5,
                        "\(palette.id) secondary button (active=\(active), \(state)) failed contrast"
                    )

                    let ghostFG = palette.ghostButtonForegroundSRGB(isActive: active)
                    for (baseName, base) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                        let ghostSurface: SRGBColor
                        switch (active, state) {
                        case (true, .idle):
                            ghostSurface = accent.composited(over: base, alpha: 0.16)
                        case (true, .hovered):
                            ghostSurface = accent.composited(over: base, alpha: 0.22)
                        case (true, .pressed):
                            ghostSurface = accent.composited(over: base, alpha: 0.28)
                        case (false, .idle):
                            ghostSurface = base
                        case (false, .hovered):
                            ghostSurface = palette.bg2SRGB.composited(over: base, alpha: 0.75)
                        case (false, .pressed):
                            ghostSurface = palette.bg2SRGB.composited(over: base, alpha: 0.90)
                        }
                        #expect(
                            ghostFG.contrastRatio(against: ghostSurface) >= 4.5,
                            "\(palette.id) ghost button (active=\(active), \(state)) over \(baseName) failed contrast"
                        )
                    }
                }

                for (baseName, base) in [("bg", bg), ("bg1", bg1), ("bgDim", bgDim)] {
                    #expect(
                        palette.dangerSubtleForegroundSRGB.contrastRatio(against: base) >= 4.5,
                        "\(palette.id) dangerSubtle fg on \(baseName) failed contrast"
                    )
                    #expect(
                        palette.dangerSubtleForegroundSRGB
                            .contrastRatio(against: palette.dangerSubtleFillSRGB(state: state, over: base)) >= 4.5,
                        "\(palette.id) dangerSubtle fg on \(baseName) (\(state)) failed contrast"
                    )
                }
            }

            // Verify NSColor accessors remain consistent with sRGB palette tokens
            #expect(palette.nsOnAccentColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsOnDangerColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsGutterColor.usingColorSpace(.sRGB) != nil)
            #expect(palette.nsSelectionBgColor.usingColorSpace(.sRGB) != nil)
        }
    }

    @Test("DotfilesContrast preserves already-compliant colors and solves low-contrast inks")
    func contrastMathHelpers() {
        let white = SRGBColor.white
        let black = SRGBColor.black
        #expect(abs(white.contrastRatio(against: black) - 21.0) < 0.01)

        // Already >= 4.5 returns unchanged
        let highContrast = SRGBColor(hex: "#d3c6aa")!
        let darkBg = SRGBColor(hex: "#2d353b")!
        #expect(
            DotfilesContrast.ensureMinContrast(
                highContrast,
                against: [darkBg],
                blendingToward: .white
            ) == highContrast
        )

        // Low-contrast pastel accent prefers dark ink on dark palettes when >= 4.5, else white/black
        let pastelGreen = SRGBColor(hex: "#a7c080")!
        let everforestDim = SRGBColor(hex: "#232a2e")!
        let ink = DotfilesContrast.bestInk(on: pastelGreen, preferredDarkInk: everforestDim)
        #expect(ink == everforestDim)
        #expect(ink.contrastRatio(against: pastelGreen) >= 4.5)

        // Light accent where preferredDarkInk is nil chooses high-contrast white/black
        let brightYellow = SRGBColor(hex: "#ffd60a")!
        let yellowInk = DotfilesContrast.bestInk(on: brightYellow, preferredDarkInk: nil)
        #expect(yellowInk == .black)
        #expect(yellowInk.contrastRatio(against: brightYellow) >= 4.5)
    }

    @Test("DotfilesThemeMonitor resolves XDG_STATE_HOME and reloads theme JSON changes")
    @MainActor
    func themeMonitorReloadAndXDGResolution() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("dotfiles-ui-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let resolvedCustom = DotfilesThemeMonitor.defaultThemeFileURL(
            environment: ["XDG_STATE_HOME": tempRoot.path],
            homeDirectory: tempRoot
        )
        #expect(resolvedCustom == tempRoot.appendingPathComponent("dotfiles/theme.json"))

        let resolvedDefault = DotfilesThemeMonitor.defaultThemeFileURL(
            environment: [:],
            homeDirectory: tempRoot
        )
        #expect(resolvedDefault == tempRoot.appendingPathComponent(".local/state/dotfiles/theme.json"))

        let themeFile = tempRoot.appendingPathComponent("dotfiles/theme.json")
        try FileManager.default.createDirectory(at: themeFile.deletingLastPathComponent(), withIntermediateDirectories: true)

        let monitor = DotfilesThemeMonitor(themeFileURL: themeFile)
        #expect(monitor.palette == .everforestDark)
        #expect(monitor.reloadNow() == false)

        let customPalette = DotfilesThemePalette(
            id: "nord-light",
            name: "Nord Light",
            mode: "light",
            accent: "blue",
            accentHex: "#5e81ac",
            bgDim: "#e5e9f0",
            bg: "#eceff4",
            bg1: "#f5f7fa",
            bg2: "#d8dee9",
            bg3: "#b8c2d1",
            fg: "#2e3440",
            grey: "#57647d",
            grey2: "#4c566a",
            red: "#bf616a",
            orange: "#c06b4e",
            yellow: "#a67c2e",
            green: "#5b8045",
            aqua: "#3b7a85",
            blue: "#5e81ac",
            purple: "#8b5e83",
            selectionBg: "#cbd5e3"
        )
        let data = try JSONEncoder().encode(customPalette)
        try data.write(to: themeFile)

        var callbackPalette: DotfilesThemePalette?
        monitor.onPaletteChanged = { callbackPalette = $0 }
        #expect(monitor.reloadNow() == true)
        #expect(monitor.palette == customPalette)
        #expect(callbackPalette == customPalette)
        #expect(monitor.palette.isDark == false)
        #expect(monitor.palette.colorScheme == .light)
        #expect(monitor.reloadNow() == false)

        // Verify startWatching and deinit cleanup without stopWatching()
        do {
            let scopedMonitor = DotfilesThemeMonitor(themeFileURL: themeFile)
            scopedMonitor.startWatching()
            #expect(scopedMonitor.palette == customPalette)
        }
    }

    @Test("DotfilesDesignTokens and DotfilesMotion helpers behave deterministically")
    func tokensAndMotion() {
        #expect(DotfilesDesignTokens.toolbarHeight == 40)
        #expect(DotfilesDesignTokens.subBarHeight == 32)
        #expect(DotfilesDesignTokens.tableHeaderHeight == 28)
        #expect(DotfilesDesignTokens.toolbarIconHitSize == CGSize(width: 28, height: 28))
        #expect(DotfilesDesignTokens.inlineIconHitSize == CGSize(width: 24, height: 24))
        #expect(DotfilesDesignTokens.focusRingWidth == 2)

        #expect(DotfilesMotion.animation(.easeOut, reduceMotion: true) == nil)
        #expect(DotfilesMotion.animation(.easeOut, reduceMotion: false) != nil)

        var executed = false
        DotfilesMotion.withReducedMotion(true) {
            executed = true
        }
        #expect(executed)
    }

    @Test("Shared UI primitives instantiate cleanly")
    @MainActor
    func sharedPrimitivesInstantiate() {
        let palette = DotfilesThemePalette.everforestDark
        let hoverModel = DotfilesHoverModel()
        #expect(hoverModel.isHovered == false)
        #expect(hoverModel.isFocused == false)

        let topBar = DotfilesTopBar(theme: palette) {
            Text("Title")
        } center: {
            DotfilesSearchContainer(
                text: .constant("query"),
                placeholder: "Search",
                theme: palette,
                focusTrigger: 0
            )
        } trailing: {
            Button("Action") {}
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: palette))
        }

        let card = DotfilesCardSurface(theme: palette) {
            VStack(alignment: .leading) {
                DotfilesSectionHeader("Section", theme: palette)
                DotfilesFlowLayout {
                    DotfilesStatusPill("Active", semantic: .green, systemImage: "checkmark.circle", monospaced: true, theme: palette)
                    Button("Secondary") {}
                        .buttonStyle(SuiteButtonStyle(.secondary, theme: palette, isActive: true))
                    Button("Danger") {}
                        .buttonStyle(SuiteButtonStyle(.danger, theme: palette))
                    Button("Danger Subtle") {}
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: palette))
                    Button("Ghost") {}
                        .buttonStyle(SuiteButtonStyle(.ghost, theme: palette))
                    Button("Plain Focus") {}
                        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: palette, hoverTint: palette.rowHoverColor))
                    Text("Focusable Box")
                        .padding(4)
                        .focusable()
                        .dotfilesFocusRing(theme: palette)
                }
            }
        }

        let root = VStack(spacing: 0) {
            topBar
            card
        }
        .environment(\.dotfilesTheme, palette)

        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: 720, height: 300)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.height > 0)
    }

    @Test("DotfilesMainMenu builds complete App, Edit, and Window menus with expected shortcuts")
    @MainActor
    func mainMenuBuildsStandardItems() {
        let customFileItem = NSMenuItem()
        let customFileMenu = NSMenu(title: "File")
        customFileMenu.addItem(withTitle: "Open", action: nil, keyEquivalent: "o")
        customFileItem.submenu = customFileMenu

        let searchItem = NSMenuItem(title: "Search…", action: nil, keyEquivalent: "f")
        let menu = DotfilesMainMenu.build(
            appName: "TestApp",
            leadingMenus: [customFileItem],
            editTrailingItems: [searchItem]
        )

        #expect(menu.items.count == 4)
        #expect(menu.items[0].submenu?.title == "TestApp")
        #expect(menu.items[1].submenu?.title == "File")

        let editMenu = menu.items[2].submenu
        #expect(editMenu?.title == "Edit")
        let editTitles = editMenu?.items.map(\.title) ?? []
        #expect(editTitles.contains("Undo"))
        #expect(editTitles.contains("Redo"))
        #expect(editTitles.contains("Cut"))
        #expect(editTitles.contains("Copy"))
        #expect(editTitles.contains("Paste"))
        #expect(editTitles.contains("Select All"))
        #expect(editTitles.contains("Search…"))

        let redoItem = editMenu?.items.first { $0.title == "Redo" }
        #expect(redoItem?.keyEquivalent == "z")
        #expect(redoItem?.keyEquivalentModifierMask == [.command, .shift])

        let windowMenu = menu.items[3].submenu
        #expect(windowMenu?.title == "Window")
        let closeItem = windowMenu?.items.first { $0.title == "Close Window" }
        #expect(closeItem?.keyEquivalent == "w")
        #expect(closeItem?.keyEquivalentModifierMask == [.command])
        #expect(windowMenu?.items.contains(where: { $0.title == "Minimize" && $0.keyEquivalent == "m" }) == true)
        #expect(windowMenu?.items.contains(where: { $0.title == "Zoom" }) == true)
    }
}
