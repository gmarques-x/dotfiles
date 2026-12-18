# Core Themes GUI & Wallpaper Palette Generator Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native macOS SwiftUI **Themes** window inside `Core.app` (opened from a plain `Themes` menu item alongside `Settings` without ellipses) with per-theme wallpaper shelves, drag-and-drop wallpaper assignment, on-device OKLCH wallpaper-to-theme generation, and shared XDG persistence read by both `Core.app` and `bin/themes`.

**Architecture:** Add a pure, unit-tested `CoreThemes` Swift library target in `apps/Core` for dotfiles path resolution, catalog + XDG user-store persistence (`~/.local/share/dotfiles/themes/`), deterministic OKLCH/WCAG palette extraction, and async `bin/themes --json-events` execution. Wire `ThemesView`, `ThemesViewModel`, and `CreateThemeSheet` into `CoreUI`, `CoreStatusMenuController`, and `AppDelegate`, and extend `bin/themes-engine.py` to merge the same XDG user store so GUI and CLI share a single source of truth without dirtying `git status`.

**Tech Stack:** Swift 6.0 (macOS 15+, AppKit, SwiftUI, CoreGraphics, ImageIO, UniformTypeIdentifiers, Swift Testing), Python 3.9+ stdlib (`bin/themes-engine.py`), Bash 3.2 (`tests/install.test.sh`).

**Spec:** `docs/superpowers/specs/2026-12-18-core-themes-gui-design.md`

## Global Constraints

- Swift 6.0 strict concurrency, macOS 15+, Apple frameworks only (zero third-party Swift packages).
- `bin/themes-engine.py` stays Python 3.9+ stdlib only (`/usr/bin/python3`); shell scripts stay Bash 3.2 compatible (`/bin/bash`).
- Menu items in `CoreStatusMenuController`: `Themes` and `Settings` have **no trailing ellipsis (`…`)**; no inline theme submenu in the menu-bar dropdown.
- `SettingsTab` keeps only its 6 Core tabs (no Themes tab in Core Settings).
- Never mutate real `~`, `/Applications`, or live `WallpaperAgent` inside unit or shell tests; never hardcode `/Users/` paths.
- Dropped images must be copied into `$XDG_DATA_HOME/dotfiles/themes/wallpapers/` so deleting the original source file never breaks the wallpaper; `~/Developer/dotfiles` stays git-clean.
- Final verification requires both `(cd apps/Core && swift test)` and `bash tests/run-all.sh` passing with exit `0`, plus rebuilding/installing `Core.app` via `bash apps/build-app.sh Core --release --install`.

## Review Focus

1. **Corrupt or missing `user-themes.json` or dangling wallpaper path:** If `$XDG_DATA_HOME/dotfiles/themes/user-themes.json` contains malformed JSON or points to a deleted file, both `bin/themes-engine.py` and `ThemeCatalogStore` fall back cleanly to built-in themes/default wallpaper without crashing (pinned in Tasks 1 & 2).
2. **Custom theme ID collision with built-in themes:** A custom theme named `"Everforest Dark"` or a handcrafted `user-themes.json` entry using `"everforest-dark"` must never overwrite or shadow a built-in theme (pinned in Tasks 1 & 2).
3. **Dropping non-image, huge, monochrome, or pure black/white files:** Non-image URLs are rejected cleanly with a user-visible notice; monochrome, pure black, pure white, and semi-transparent images produce valid WCAG-compliant 6-digit hex palettes without NaN or divide-by-zero (pinned in Tasks 2 & 3).
4. **Deleting the currently active custom theme or currently selected shelf wallpaper:** Deleting an active custom theme switches cleanly to `everforest-dark` and removes unreferenced copied wallpapers; deleting the selected custom wallpaper on a shelf falls back to the theme's built-in default (pinned in Tasks 2 & 4).
5. **Launching `/Applications/Core.app` with minimal GUI `PATH`:** Resolving `bin/themes` and `themes/palettes.json` without `DOTFILES` or `~/.local/bin` in `PATH` succeeds by following the `~/.local/bin/themes` symlink (pinned in Task 2).

---

### Task 1: Shared XDG User Themes & Shelves in `bin/themes-engine.py`

**Files:**
- Modify: `bin/themes-engine.py`
- Modify: `bin/themes`
- Modify: `tests/install.test.sh`

**Interfaces:**
- Produces CLI & file contract consumed by `CoreThemes`:
  - `$XDG_DATA_HOME/dotfiles/themes/user-themes.json` (overridable via `THEMES_USER_DIR`) with `{"version": 1, "custom_themes": [...], "shelves": {"<tid>": {"selected": "...", "wallpapers": [...]}}}`
  - `themes --wallpaper <path> [--only wallpaper] [<id>]`
  - `themes list` prints built-in and custom themes; `themes <custom-id>` and `themes --json-events <custom-id>` apply custom themes across all 8 targets.

- [ ] **Step 1: Add failing sandboxed tests in `tests/install.test.sh`**

Add assertions inside `tests/install.test.sh` (section `2b4`) testing:
- `THEMES_USER_DIR="$SB_USER_THEMES"` with a valid `user-themes.json` containing:
  - one custom theme `custom-ocean-mist` (`custom: true`, `wallpaper: "wallpapers/custom-ocean-mist.jpg"`),
  - a colliding custom entry attempting `id: "everforest-dark"` (must be ignored so built-in `Everforest Dark` wins),
  - a shelf entry for `nord-dark` selecting `wallpapers/nord-custom.jpg`.
- `themes list` includes `custom-ocean-mist`.
- `themes --json-events custom-ocean-mist` succeeds across all 8 targets (`ghostty`, `rex`, `cli`, `vscode`, `chrome`, `antigravity`, `apps`, `wallpaper`) and writes the custom wallpaper URI to sandboxed `Index.plist`.
- `themes --only wallpaper nord-dark` applies `nord-custom.jpg` from `shelves["nord-dark"]["selected"]`.
- `themes --only wallpaper --wallpaper "$EXPLICIT_IMG" nord-dark` applies `$EXPLICIT_IMG` directly.
- Malformed JSON in `user-themes.json` still allows `themes current` and `themes --only wallpaper everforest-dark` to succeed using built-in `everforest-dark.jpg`.

- [ ] **Step 2: Run `bash tests/install.test.sh` to verify new tests fail**

Run: `bash tests/install.test.sh`
Expected: FAIL because `THEMES_USER_DIR`, `user-themes.json` merging, and `--wallpaper` do not exist yet.

- [ ] **Step 3: Implement XDG user-store merge, shelf resolution, and `--wallpaper` in `bin/themes-engine.py` and `bin/themes`**

In `bin/themes-engine.py`:
- Add `xdg_data_home() -> Path` (`$XDG_DATA_HOME` or `~/.local/share`) and `user_themes_dir() -> Path` (`THEMES_USER_DIR` env override or `xdg_data_home() / "dotfiles" / "themes"`).
- Add `load_user_themes_store() -> Dict[str, Any]` reading `user_themes_dir() / "user-themes.json"`; return `{}` on missing or malformed JSON.
- Add `is_valid_theme_entry(entry: Any) -> bool` checking required string color keys (`id`, `name`, `mode`, `bg_dim`, `bg`, `bg1`, `bg2`, `bg3`, `fg`, `grey`, `grey2`, `red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple`) and 16-element `ansi` list.
- Update `load_manifest(dot: Path)` to append valid `custom_themes` whose `id` is not already in `by_id` (marking `entry.setdefault("custom", True)`), preserving built-in themes unchanged.
- Update `wallpaper_path_for_theme(dot: Path, theme: Dict[str, Any], override_path: Optional[str] = None) -> Optional[Path]`:
  1. If `override_path` is provided and is an existing file, return it.
  2. Check `shelves.get(tid, {}).get("selected")` from `load_user_themes_store()`: if non-empty and not `"default"`, resolve relative paths against `user_themes_dir()` first then `dot / "themes"`.
  3. Fall back to `theme.get("wallpaper")` (searching `user_themes_dir()` first when `theme.get("custom")` is truthy, otherwise `dot / "themes"` first, then the other), then `dot / "themes" / "wallpapers" / f"{tid}.<ext>"`.
- Thread `wallpaper_override: Optional[str] = None` through `apply_wallpaper`, `run_cascade`, and CLI parser (`--wallpaper <path>`). Update `usage()` and `bin/themes` header comment.

- [ ] **Step 4: Run `bash tests/run-all.sh` to verify pass**

Run: `bash tests/run-all.sh`
Expected: PASS (exit `0`).

---

### Task 2: `CoreThemes` Swift Module — Paths, Catalog Store, Shelf Drop Import & `bin/themes` Runner

**Files:**
- Modify: `apps/Core/Package.swift`
- Create: `apps/Core/Sources/CoreThemes/DotfilesPaths.swift`
- Create: `apps/Core/Sources/CoreThemes/ThemeModels.swift`
- Create: `apps/Core/Sources/CoreThemes/ThemeCatalogStore.swift`
- Create: `apps/Core/Sources/CoreThemes/ThemeApplyRunner.swift`
- Create: `apps/Core/Tests/CoreThemesTests/CoreThemesTests.swift`

**Interfaces:**
- Produces (public API in `CoreThemes`):
  - `DotfilesPaths`: `init(dotfilesDirectory: URL, themesCLIURL: URL, userThemesDirectory: URL, activeThemeStateURL: URL)`, `static func resolve(environment:homeDirectory:fileManager:) -> DotfilesPaths`
  - `ThemeMode: String, Codable, Sendable` (`.dark`, `.light`)
  - `ThemeAccent: String, CaseIterable, Codable, Sendable` (`.red`, `.orange`, `.yellow`, `.green`, `.aqua`, `.blue`, `.purple`)
  - `ThemeEntry: Codable, Identifiable, Equatable, Sendable` (matches `themes/palettes.json` + `custom: Bool?`)
  - `WallpaperItem: Identifiable, Equatable, Sendable` (`id`, `relativePath`, `fileURL`, `isBuiltIn`, `displayName`)
  - `ThemeCatalogSnapshot: Equatable, Sendable` (`builtInThemes`, `customThemes`, `allThemes`, `activeThemeID`, `shelves: [String: [WallpaperItem]]`, `selectedWallpaperPath: [String: String]`)
  - `ThemeCatalogStore`: `loadSnapshot() -> ThemeCatalogSnapshot`, `addWallpaper(from sourceURL: URL, toThemeID: String) throws -> WallpaperItem`, `selectWallpaper(_ item: WallpaperItem, forThemeID: String) throws`, `removeWallpaper(_ item: WallpaperItem, fromThemeID: String) throws`, `saveCustomTheme(_ entry: ThemeEntry, sourceImageURL: URL) throws -> ThemeEntry`, `deleteCustomTheme(id: String) throws -> Bool`, `uniqueCustomThemeID(forName: String) -> String`, `static func isSupportedImageURL(_ url: URL) -> Bool`
  - `ThemeApplyEvent: Codable, Equatable, Sendable` (`target`, `status`, `detail`)
  - `ThemeApplyRunner`: `apply(themeID: String, onlyTarget: String?, wallpaperOverride: URL?, onEvent: @escaping @Sendable (ThemeApplyEvent) -> Void) async -> Int32`

- [ ] **Step 1: Wire `CoreThemes` and `CoreThemesTests` in `apps/Core/Package.swift` and write failing `CoreThemesTests`**

In `apps/Core/Package.swift`: add `.library(name: "CoreThemes", targets: ["CoreThemes"])`, `.target(name: "CoreThemes")`, add `"CoreThemes"` to `CoreUI` dependencies, and add `.testTarget(name: "CoreThemesTests", dependencies: ["CoreThemes"])`.

In `apps/Core/Tests/CoreThemesTests/CoreThemesTests.swift`, write Swift Testing `@Test` cases covering:
- `DotfilesPaths.resolve` follows a symlinked `~/.local/bin/themes` when `DOTFILES` is unset and `PATH` is empty.
- `ThemeCatalogStore.loadSnapshot()` loads built-in themes + custom themes, ignores corrupt `user-themes.json`, and prevents custom IDs from shadowing built-in IDs.
- `addWallpaper(from:toThemeID:)` copies the image into `userThemesDirectory/wallpapers/` (surviving deletion of the source file), appends it to the theme shelf, selects it, and rejects non-image extensions (`.txt`).
- `removeWallpaper(_:fromThemeID:)` refuses to delete a built-in default wallpaper and falls back selection to built-in default when removing the currently selected custom wallpaper.
- `saveCustomTheme(_:sourceImageURL:)` generates a unique `custom-<slug>` ID avoiding built-in collisions, persists `user-themes.json` atomically, and `deleteCustomTheme(id:)` removes the theme, shelf, and unreferenced wallpaper file.
- `ThemeApplyRunner` invokes an executable stub script emitting JSON lines and delivers all parsed `ThemeApplyEvent` values in order with exit code `0`.

- [ ] **Step 2: Run `(cd apps/Core && swift test --filter CoreThemesTests)` to verify failure**

Run: `(cd apps/Core && swift test --filter CoreThemesTests)`
Expected: FAIL (missing `CoreThemes` source files).

- [ ] **Step 3: Implement `DotfilesPaths.swift`, `ThemeModels.swift`, `ThemeCatalogStore.swift`, and `ThemeApplyRunner.swift`**

- `DotfilesPaths`: resolves `DOTFILES` via env → `URL(fileURLWithPath: "~/.local/bin/themes").resolvingSymlinksInPath()` → `~/Developer/dotfiles`; resolves XDG data/state roots cleanly.
- `ThemeCatalogStore`: uses atomic `Data.write(to:options: .atomic)` for `user-themes.json`; validates image extensions (`jpg`, `jpeg`, `png`, `heic`, `webp`, `tiff`, `tif`) and readable image header via `CGImageSourceCreateWithURL`; never modifies `themes/palettes.json` or repo wallpapers; cleans up unreferenced user wallpaper files on delete.
- `ThemeApplyRunner`: runs `Process` off the main thread (`Task.detached` + `Pipe` readability handler or async line reading), sets `XDG_DATA_HOME` / `XDG_STATE_HOME` / `DOTFILES` cleanly, decodes each JSON event line, and returns termination status.

- [ ] **Step 4: Run `(cd apps/Core && swift test --filter CoreThemesTests)` to verify pass**

Run: `(cd apps/Core && swift test --filter CoreThemesTests)`
Expected: PASS.

---

### Task 3: `WallpaperPaletteExtractor` — On-Device OKLCH Color Extraction & Contrast-Safe Palette Synthesis

**Files:**
- Create: `apps/Core/Sources/CoreThemes/WallpaperPaletteExtractor.swift`
- Modify: `apps/Core/Tests/CoreThemesTests/CoreThemesTests.swift`

**Interfaces:**
- Consumes: `ThemeEntry`, `ThemeMode`, `ThemeAccent` from Task 2.
- Produces:
  - `ExtractedWallpaperPalette: Equatable, Sendable` (`suggestedAccent: ThemeAccent`, `dominantSwatches: [String]`, `entry: ThemeEntry`)
  - `WallpaperPaletteExtractor`:
    - `static func extract(fromImageURL url: URL, name: String, id: String, mode: ThemeMode, accentOverride: ThemeAccent? = nil) throws -> ExtractedWallpaperPalette`
    - `static func extract(from cgImage: CGImage, name: String, id: String, mode: ThemeMode, accentOverride: ThemeAccent? = nil) -> ExtractedWallpaperPalette`
    - `static func contrastRatio(hexA: String, hexB: String) -> Double`
    - `static func cleanedThemeName(from url: URL) -> String`

- [ ] **Step 1: Write failing palette extraction tests in `CoreThemesTests.swift`**

Add `@Test` cases using programmatic `CGImage` fixtures:
- Colorful landscape-like gradient image (deep teal/forest + warm amber/coral highlights) in both `.dark` and `.light`:
  - Deterministic across repeated calls.
  - All color fields match `^#[0-9a-f]{6}$` and `ansi.count == 16`.
  - WCAG contrast floors hold: `contrastRatio(fg, bg) >= 7.0`, `contrastRatio(grey2, bg) >= 4.5`, `contrastRatio(grey, bg) >= 3.2`, and every semantic color (`red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple`) has `contrastRatio(color, bg) >= 4.5`.
  - Dark mode `bg` luminance < 0.15; Light mode `bg` luminance > 0.70.
  - `accentOverride` overrides `entry.accent` cleanly.
- Edge-case `CGImage` fixtures: pure black `#000000`, pure white `#ffffff`, flat mid-grey `#808080`, and mostly transparent PNG — all produce valid hexes and meet WCAG contrast floors without NaN or crashes.
- `cleanedThemeName(from:)` converts `mountain_sunset-4k.jpg` → `"Mountain Sunset 4k"`.

- [ ] **Step 2: Run `(cd apps/Core && swift test --filter CoreThemesTests)` to verify failure**

Run: `(cd apps/Core && swift test --filter CoreThemesTests)`
Expected: FAIL (`WallpaperPaletteExtractor` not defined).

- [ ] **Step 3: Implement `WallpaperPaletteExtractor.swift`**

- Downscale input image via `CGContext` to ≤ 160×160 RGBA8 sRGB.
- Convert opaque pixels (`alpha >= 128`) to OKLab/OKLCH (`L`, `C`, `h`).
- Deterministic k-means++ (`k = 10`, fixed deterministic seed/selection) to find dominant background hue and salient chromatic clusters.
- Synthesize surfaces (`bg_dim..bg3`) with clamped chroma (`<= 0.025` dark, `<= 0.018` light), derive `fg`/`grey`/`grey2` and 7 semantic hues anchored to image chromatic clusters within hue tolerance, and run binary-search OKLCH lightness adjustment with gamut clamping to guarantee WCAG contrast floors (`>= 7.0` fg, `>= 4.5` grey2 & semantic hues, `>= 3.2` grey).
- Build `ansi[0..15]`, `selection_bg`, `bat = "ansi"`, `nvim_colorscheme`/`vim_colorscheme` (`"habamax"` dark / `"lunaperche"` light), and `custom = true`.

- [ ] **Step 4: Run `(cd apps/Core && swift test --filter CoreThemesTests)` to verify pass**

Run: `(cd apps/Core && swift test --filter CoreThemesTests)`
Expected: PASS.

---

### Task 4: `CoreUI` Menu Update, `ThemesViewModel`, `ThemesView`, `CreateThemeSheet` & `AppDelegate` Wiring

**Files:**
- Modify: `apps/Core/Sources/CoreUI/CoreStatusMenu.swift`
- Modify: `apps/Core/Sources/CoreUI/AppDelegate.swift`
- Create: `apps/Core/Sources/CoreUI/ThemesViewModel.swift`
- Create: `apps/Core/Sources/CoreUI/ThemesView.swift`
- Create: `apps/Core/Sources/CoreUI/CreateThemeSheet.swift`
- Modify: `apps/Core/Tests/CoreAppTests/CoreAppTests.swift`

**Interfaces:**
- Consumes: `CoreThemes` (`DotfilesPaths`, `ThemeCatalogStore`, `WallpaperPaletteExtractor`, `ThemeApplyRunner`, `ThemeEntry`, `WallpaperItem`, `ThemeApplyEvent`).
- Produces:
  - `CoreStatusMenuController.init(onOpenThemes:onOpenSettings:onReloadConfig:onQuit:)` with 5 items: `Themes` (`⌘T`), `Settings` (`⌘,`), `Reload Config` (`⌘R`), separator, `Quit Core` (`⌘Q`) — no ellipses on `Themes` or `Settings`.
  - `ThemesViewModel`, `ThemesView`, `CreateThemeSheet`, and `AppDelegate.openThemesWindow()`.

- [ ] **Step 1: Update `CoreAppTests.swift` with failing tests for the updated menu and Themes UI**

- Update `statusMenuBuildsNativeSystemItems` and `statusMenuDispatchesActions` to expect 5 items: `Themes` (`⌘T`), `Settings` (`⌘,`), `Reload Config` (`⌘R`), separator, `Quit Core` (`⌘Q`), asserting neither `Themes` nor `Settings` contains `…` or `...`, and verifying all 4 callbacks dispatch.
- Keep `settingsTabOrderMatchesCoreSpec` verifying `SettingsTab` still has only its 6 Core tabs (no Themes tab).
- Add tests instantiating `ThemesViewModel`, `ThemesView`, and `CreateThemeSheet` against a sandboxed temp `ThemeCatalogStore` verifying filtering (`All`/`Dark`/`Light`), shelf selection, custom theme creation draft mode switching, and active-theme deletion fallback to `everforest-dark`.

- [ ] **Step 2: Run `(cd apps/Core && swift test --filter CoreAppTests)` to verify failure**

Run: `(cd apps/Core && swift test --filter CoreAppTests)`
Expected: FAIL.

- [ ] **Step 3: Implement `CoreStatusMenu.swift`, `ThemesViewModel.swift`, `ThemesView.swift`, `CreateThemeSheet.swift`, and `AppDelegate.swift`**

- `CoreStatusMenu.swift`: add `onOpenThemes` callback and `Themes` (`⌘T`, `paintpalette`) item at index 0; change `"Settings…"` → `"Settings"`.
- `ThemesViewModel.swift`: `@MainActor @Observable` managing `ThemeCatalogSnapshot`, `filter: ThemeModeFilter` (`all`, `dark`, `light`), `selectedThemeID`, `isApplying`, `targetStatuses: [String: ThemeApplyEvent]`, `statusBanner`, `createDraft: CreateThemeDraft?`, `pendingDeleteTheme: ThemeEntry?`, `theme: DotfilesThemePalette` (live-synced from `DotfilesThemeMonitor`), thumbnail cache (`NSCache<NSURL, NSImage>` downsampled via `CGImageSourceCreateThumbnailAtIndex`).
  - `dropImage(urls: [URL], ontoThemeID: String)`: validates first image URL, copies into shelf via `ThemeCatalogStore.addWallpaper`, refreshes snapshot, selects that theme, and applies wallpaper (`--only wallpaper` if already active theme, or full apply if switching? Better: if active theme, `--only wallpaper`; if inactive theme, updates shelf selection & preview and offers one-click Apply — or applies immediately when dropped onto a theme row as specified in spec §5.5!). Per spec §5.5: dropping onto a theme row or shelf copies, selects, and applies it (if active theme → `--only wallpaper <id>`; if inactive theme → switches & applies `<id>` with the newly dropped wallpaper!).
  - `dropImageToCreateTheme(urls: [URL])` / `openCreateFromWallpaperPanel()`: validates image, runs `WallpaperPaletteExtractor.extract` off main thread, presents `CreateThemeSheet`.
  - `saveDraftAndApply()`: saves custom theme via `ThemeCatalogStore.saveCustomTheme`, reloads snapshot, selects and applies the new custom theme.
  - `deleteCustomTheme(_ entry: ThemeEntry)`: deletes via `ThemeCatalogStore.deleteCustomTheme`, and if it was active, applies `everforest-dark`.
- `ThemesView.swift`:
  - `NavigationSplitView` themed with `model.theme` (matching `SettingsView` styling).
  - Left sidebar: `All | Dark | Light` filter, `Built-in` & `Custom` sections, swatch dots, active badge, per-row `.onDrop(of: [.fileURL], ...)` with accent highlight border.
  - Top action bar / drop zone: `Create from Wallpaper` button that is also a drop target (`.onDrop(of: [.fileURL], ...)`), highlighting in accent color when dragging an image over it.
  - Right detail pane: Theme header (`Apply Theme` / `Active` + `Re-apply`, `Delete` for custom themes), hero 16:9 wallpaper preview, 9-swatch palette bar, per-theme wallpaper shelf grid (thumbnails + `Default` badge on built-in + hover `×` delete button on user-added + `+ Drop Wallpaper` card with drop support and `NSOpenPanel`), and compact live apply status bar showing per-target status pills.
- `CreateThemeSheet.swift`: wallpaper preview, editable name field, Dark/Light segmented picker (re-extracts live), 7-hue accent selector, live mini terminal & UI preview card, `Cancel` / `Save & Apply`.
- `AppDelegate.swift`: wire `onOpenThemes`, `openThemesWindow()`, `themesWindow` lifecycle, and `applyThemeToApplication(_:)` syncing both `settingsWindow` and `themesWindow` + `themesModel?.theme`.

- [ ] **Step 4: Run `(cd apps/Core && swift test)` to verify all Core Swift tests pass**

Run: `(cd apps/Core && swift test)`
Expected: PASS (all suites including `CoreThemesTests` and `CoreAppTests`).

---

### Task 5: Build & Install `/Applications/Core.app`, Full Verification & Documentation

**Files:**
- Modify: `README.md`
- Modify: `~/Notes/Projects/dotfiles.md`

- [ ] **Step 1: Update `README.md` and `~/Notes/Projects/dotfiles.md`**

Document the new `Themes` window inside `Core.app` (per-theme wallpaper shelves, drag-and-drop wallpaper assignment, on-device OKLCH wallpaper-to-theme generator, shared `~/.local/share/dotfiles/themes/` store).

- [ ] **Step 2: Run full Swift and shell CI suites**

Run:
```sh
(cd apps/Core && swift test)
bash tests/run-all.sh
```
Expected: both exit `0` with zero failures.

- [ ] **Step 3: Build & install signed `/Applications/Core.app`**

Run: `bash apps/build-app.sh Core --release --install`
Expected: builds `Core.app` + `CoreHIDGuard`, signs with `"Dotfiles Local"`, installs to `/Applications/Core.app`, exits `0`.

- [ ] **Step 4: Restart `Core.app` cleanly if running and confirm live menu/window readiness**

Check `pgrep -x Core`; if running, relaunch `/Applications/Core.app` cleanly so the user immediately sees the new `Themes` and `Settings` menu items without ellipses.
