# Core Themes GUI & Wallpaper Palette Generator — Design

**Date:** 2026-12-18
**Status:** Implemented
**Scope:** Native `Themes` GUI inside `Core.app` (`apps/Core`) + shared XDG user themes/wallpapers store in `bin/themes-engine.py`

---

## 1. Intent & Why

The dotfiles suite currently switches 14 curated themes across 8 targets (`ghostty`, `rex`, `cli`, `vscode`, `chrome`, `antigravity`, `apps`, `wallpaper`) via `bin/themes`. While fast from a shell, browsing themes visually, previewing or swapping wallpapers, and turning a newly found wallpaper into a matching system-wide palette are inherently visual workflows.

Embedding a native **Themes** window directly inside `Core.app` makes theme and wallpaper management a first-class part of the dotfiles suite—with zero extra menu-bar icon, zero extra app bundle, live self-theming via `DotfilesThemeMonitor`, and full parity with the `bin/themes` CLI.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- Add a plain `Themes` item to `Core.app`'s menu-bar dropdown (and remove the trailing ellipsis from `Settings…` → `Settings`); no inline theme picker/submenu in the dropdown.
- Provide a native macOS 15+ SwiftUI `Themes` window inside `Core.app` that:
  - Lists all built-in themes (from `themes/palettes.json`) and user-generated custom themes, filterable by `All` / `Dark` / `Light`, showing active status and color swatches.
  - Implements a **per-theme wallpaper shelf**: every theme shows its built-in default wallpaper (when built-in) plus any user-added wallpapers dropped onto that theme; clicking a wallpaper selects it for that theme and applies it.
  - Supports **drag-and-drop** of image files (`.jpg`, `.jpeg`, `.png`, `.heic`, `.webp`, `.tiff`) in two distinct ways:
    1. **Onto a theme row or the selected theme's wallpaper shelf** → copies the image into the user store, attaches and selects it on that theme's shelf, focuses that theme's preview, and immediately runs `bin/themes --only wallpaper` when dropped on the active theme (inactive themes stay selected on their shelf until `Apply Theme` is clicked, avoiding unexpected Rex relaunches or split states).
    2. **Onto a dedicated "Create Theme from Wallpaper" drop zone** (or `+` file picker button) → extracts a complete, contrast-checked theme palette locally on-device from the image, previews it with Dark/Light mode toggle and editable name, and saves + applies it as a custom theme.
  - Allows deleting user-added wallpapers from a theme's shelf (never deleting built-in repo wallpapers) and deleting custom generated themes (never deleting built-in themes).
  - Applies themes and wallpaper changes through `bin/themes` (`--json-events`) so all 8 targets (`ghostty`, `rex`, `cli`, `vscode`, `chrome`, `antigravity`, `apps`, `wallpaper`) stay 100% synchronized.
- Keep `Core.app`, `bin/themes`, `themes/palettes.json`, and `themes/wallpapers/` unified as part of the dotfiles suite while keeping `~/Developer/dotfiles` git-clean when users drop personal photos or generate custom themes.

### Non-Goals
- Do not build a standalone `Themes.app` bundle or add a second menu-bar icon.
- Do not add a Themes tab inside `Core Settings` (`SettingsTab` keeps its 6 Core tabs: General, Hyperkey, Windows, Launcher, Switcher, Permissions).
- Do not reimplement the 8-target apply cascade in Swift; `bin/themes-engine.py` remains the single source of truth for applying themes.
- Do not touch macOS system Dark/Light appearance, accent color, or pointer color.
- Do not call external cloud AI APIs or require API keys for wallpaper-to-theme palette generation.

### Anti-Goals
- Never break a wallpaper if the user deletes or moves the original file from `~/Downloads` after dragging it into Themes (dropped images must be copied into the XDG user wallpaper store).
- Never dirty `git status` in `~/Developer/dotfiles` when dropping wallpapers or creating custom themes.
- Never hardcode `/Users/...` paths in Swift or Python.
- Never mutate real `~`, `/Applications`, or `WallpaperAgent` inside unit or shell tests.

---

## 3. Constraints

- **Swift:** Swift 6.0 strict concurrency, macOS 15+ (`apps/Core/Package.swift`), no third-party Swift package dependencies (Apple frameworks only: `AppKit`, `SwiftUI`, `CoreGraphics`, `ImageIO`, `UniformTypeIdentifiers`).
- **Python & Shell:** `bin/themes-engine.py` remains Python 3.9+ stdlib only (`/usr/bin/python3`); `install.sh` and tests remain Bash 3.2 compatible (`/bin/bash`).
- **Signing & Install:** Built and installed via existing `apps/build-app.sh Core --release --install` (which signs with `"Dotfiles Local"` to preserve TCC permissions).
- **Testing:** Both `(cd apps/Core && swift test)` and `bash tests/run-all.sh` must pass with exit `0`.

---

## 4. Approaches Considered

### Approach 1: Dedicated `CoreThemes` Swift module + shared XDG user store read by `bin/themes-engine.py` *(Selected)*
- Add a pure, unit-testable `CoreThemes` library target in `apps/Core/Package.swift` for catalog loading, user-store persistence, on-device OKLCH palette extraction, and async `bin/themes --json-events` execution.
- Add `ThemesView` / `ThemesViewModel` in `CoreUI` and wire a dedicated `themesWindow` into `AppDelegate` and `CoreStatusMenuController`.
- Store user-dropped wallpapers and custom generated themes under `$XDG_DATA_HOME/dotfiles/themes/` (`~/.local/share/dotfiles/themes/`). Extend `bin/themes-engine.py` to merge that user store with `themes/palettes.json`.
- **Trade-off:** Custom themes and dropped photos are machine-local rather than git-tracked, in exchange for a clean git repo, zero repo bloat from dropped photos, and 100% parity between `Core.app` and `bin/themes` CLI.

### Approach 2: Store custom themes & dropped wallpapers inside `~/Developer/dotfiles/themes/`
- Same Swift UI/engine architecture, writing custom themes into `themes/custom-themes.json` and dropped photos into `themes/wallpapers/`.
- **Trade-off:** Simplifies git syncing of custom themes, but every dropped wallpaper dirties `git status` and risks committing large personal images into the dotfiles repo.

### Approach 3: Pure-Swift reimplementation of the 8-target apply cascade *(Rejected)*
- Port all 8 theme targets (`ghostty`, `rex`, 12 CLI hooks, `vscode`, `chrome`, `antigravity`, `apps`, `wallpaper`) into Swift.
- **Trade-off:** Duplicates ~2,100 lines of tested Python logic and creates guaranteed drift between GUI and CLI.

---

## 5. Architecture & Data Model

### 5.1 Dotfiles & CLI Path Resolution (inside `Core.app`)
When launched from `/Applications/Core.app`, `PATH` does not contain `~/.local/bin` and `DOTFILES` is unset. `DotfilesPaths` in `CoreThemes` resolves paths in order:
1. `DOTFILES` environment variable (if set and contains `themes/palettes.json` + `bin/themes`).
2. Follow symlink at `~/.local/bin/themes` (installed by `install.sh`) → its resolved parent's parent is `DOTFILES`.
3. Fallback to `~/Developer/dotfiles` (if `themes/palettes.json` exists).

User data root resolves via `$XDG_DATA_HOME/dotfiles/themes` (default `~/.local/share/dotfiles/themes`). Active theme state resolves via `$XDG_STATE_HOME/dotfiles/theme` (default `~/.local/state/dotfiles/theme`).

### 5.2 Shared XDG User Store (`$XDG_DATA_HOME/dotfiles/themes/`)
Directory layout:
```text
~/.local/share/dotfiles/themes/
├── user-themes.json       # Custom generated themes + per-theme wallpaper shelves & selections
└── wallpapers/            # Copied user-dropped wallpapers (<uuid-or-slug>.<ext>)
```

Schema of `user-themes.json` (version `1`, written atomically via temp file + rename):
```json
{
  "version": 1,
  "custom_themes": [
    {
      "id": "custom-ocean-mist",
      "family": "custom-ocean-mist",
      "name": "Ocean Mist",
      "mode": "dark",
      "accent": "aqua",
      "bg_dim": "#192229",
      "bg": "#212d36",
      "bg1": "#293843",
      "bg2": "#344654",
      "bg3": "#435869",
      "fg": "#dce5eb",
      "grey": "#6c7f8e",
      "grey2": "#889bab",
      "red": "#e37b7f",
      "orange": "#e69c73",
      "yellow": "#dfc17b",
      "green": "#8ec48a",
      "aqua": "#6ec5c2",
      "blue": "#74a8e0",
      "purple": "#b994de",
      "selection_bg": "#344654",
      "ansi": ["...", "... 16 hex colors ..."],
      "bat": "ansi",
      "yazi": "",
      "nvim_colorscheme": "habamax",
      "nvim_pre": "",
      "vim_colorscheme": "habamax",
      "vim_pre": "",
      "vim_plugin": "",
      "wallpaper": "wallpapers/custom-ocean-mist-a1b2c3d4.jpg",
      "custom": true
    }
  ],
  "shelves": {
    "everforest-dark": {
      "selected": "wallpapers/everforest-dark-8f3c1e2a.jpg",
      "wallpapers": [
        "wallpapers/everforest-dark-8f3c1e2a.jpg"
      ]
    }
  }
}
```
- **Path conventions:**
  - Built-in wallpaper paths (in `palettes.json`) are relative to `<DOTFILES>/themes/` (e.g. `wallpapers/everforest-dark.jpg`).
  - User wallpaper paths (in `user-themes.json`) are relative to `$XDG_DATA_HOME/dotfiles/themes/` (e.g. `wallpapers/<file>`), or absolute if ever explicitly provided.
  - When `shelves[tid].selected` is absent or `"default"`, the theme uses its built-in `palettes.json` wallpaper (or the first available wallpaper on a custom theme).
  - For a built-in theme, its shelf always starts with its built-in default wallpaper (marked `isBuiltIn = true`, non-deletable), followed by `shelves[tid].wallpapers` (deletable; deleting the selected one falls back to the built-in default and updates `selected`).
  - For a custom theme, its initial wallpaper is stored in `custom_themes[].wallpaper` (plus any extra dropped ones in `shelves[tid].wallpapers`), and the whole custom theme can be deleted (removing its entry, its shelf, and any unreferenced copied wallpapers in `wallpapers/`; if it was the active theme, `Core.app` switches cleanly to `everforest-dark`).

### 5.3 `bin/themes-engine.py` Extensions
- Add `xdg_data_home()` and `user_themes_dir()` (`$XDG_DATA_HOME/dotfiles/themes`, overridable via `THEMES_USER_DIR` for sandboxed tests).
- Update `load_manifest(dot)` to load built-in `themes/palettes.json`, then merge valid `custom_themes` from `user-themes.json` (ignoring malformed JSON safely and never allowing a custom theme to overwrite a built-in theme ID).
- Update `wallpaper_path_for_theme(dot, theme)` to consult `shelves[tid].selected` from `user-themes.json` first (resolving relative paths against `user_themes_dir()`, falling back to `<dot>/themes/`), then fall back to the theme's `wallpaper` field (checking `user_themes_dir()` for custom themes and `<dot>/themes/` for built-in themes).
- Add optional CLI flag `--wallpaper <path>` to `bin/themes` so `themes --only wallpaper --wallpaper <path> [<id>]` can apply a specific image directly if desired, while `themes <id>` and `themes --only wallpaper` automatically honor `shelves[tid].selected`.
- `themes list` lists built-in themes followed by custom themes (annotated cleanly so users can invoke any custom theme from the terminal just like built-in ones).
- `install.sh --uninstall` does **not** delete `$XDG_DATA_HOME/dotfiles/themes/` (preserves user-created themes and dropped photos).

### 5.4 On-Device Wallpaper Palette Extraction (`WallpaperPaletteExtractor` in `CoreThemes`)
Given any dropped image (`CGImage` decoded via `ImageIO` downscaled to max 160×160 for <50ms speed):
1. Sample RGB pixels (ignoring alpha < 0.5) and convert to **OKLCH** `(L, C, h)` perceptually uniform color space.
2. Run deterministic k-means++ clustering (`k = 10`, fixed seed so identical images produce identical palettes) to extract dominant neutral/surface tones and chromatic accent candidates.
3. Synthesize either a **Dark** or **Light** theme (user can toggle Dark/Light live in the creation sheet before saving):
   - **Surfaces (`bg_dim`, `bg`, `bg1`, `bg2`, `bg3`):** Take the dominant low-chroma background hue `h_bg` from the image, clamp chroma softly (`C ≤ 0.025` dark, `C ≤ 0.018` light) so surfaces remain tinted by the wallpaper without garish saturation, and step lightness cleanly (`Dark`: `L ≈ 0.19, 0.23, 0.28, 0.34, 0.40`; `Light`: `L ≈ 0.92, 0.96, 0.90, 0.84, 0.77`).
   - **Foreground & Greys (`fg`, `grey`, `grey2`):** Derived from `h_bg` / warm-or-cool complementary tint and verified to meet **WCAG AA contrast** (`fg` on `bg` ≥ 7.0:1; `grey2` on `bg` ≥ 4.5:1; `grey` on `bg` ≥ 3.2:1).
   - **7 Semantic Hues (`red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple`):** Anchor each semantic slot to the closest chromatic cluster in the image when within hue tolerance, or harmonize smoothly toward the image's dominant chromatic temperature and saturation, adjusting OKLCH lightness until every semantic color achieves ≥ 4.5:1 contrast against `bg`.
   - **Primary Accent (`accent`):** Choose the semantic slot (`red` | `orange` | `yellow` | `green` | `aqua` | `blue` | `purple`) closest to the image's highest-salience chromatic cluster.
   - **ANSI 16 (`ansi[0..15]`) & `selection_bg`:** Deterministically derived from the synthesized surfaces, foreground, and 7 semantic hues so terminal output, `eza`, `bat`, `starship`, `fastfetch`, `vscode`, `chrome`, `antigravity`, and `Core.app`/`VPN.app` all look cohesive.
   - **Editor fallbacks:** `bat = "ansi"`, `nvim_colorscheme = "habamax"` (dark) or `"lunaperche"` (light), `vim_colorscheme` matching.

### 5.5 Menu Bar & Window UX (`CoreUI`)
- **`CoreStatusMenuController` (`CoreStatusMenu.swift`):**
  - Item 0: `Themes` (`⌘T`, SF Symbol `paintpalette`, **no ellipsis**) → calls `onOpenThemes()`
  - Item 1: `Settings` (`⌘,`, SF Symbol `gearshape`, **no ellipsis**) → calls `onOpenSettings()`
  - Item 2: `Reload Config` (`⌘R`, SF Symbol `arrow.clockwise`)
  - Item 3: separator
  - Item 4: `Quit Core` (`⌘Q`, SF Symbol `power`)
- **`AppDelegate.swift`:**
  - Adds `private var themesWindow: NSWindow?` and `private var themesModel: ThemesViewModel?`.
  - `openThemesWindow()` reloads catalog + active theme from disk, creates or focuses a resizable `NSWindow` (default `860 × 600`, min `760 × 520`, title `"Themes"`, live-themed appearance & background synced inside `applyThemeToApplication(_:)` alongside `settingsWindow`).
- **`ThemesView` (`CoreUI`):**
  - `NavigationSplitView` matching `Core Settings` native macOS aesthetic, styled with `DotfilesThemePalette`:
    - **Toolbar / Header:** `All | Dark | Light` segmented filter + `"Create from Wallpaper"` button (also a drop target) + subtle `"Drop image anywhere on a theme or '+' to create"` affordance.
    - **Left Sidebar:**
      - `Built-in` section (14 themes) and `Custom` section (user-generated themes, shown when non-empty).
      - Each row displays a mini wallpaper thumbnail or swatch strip, theme name, Dark/Light badge, and active dot (`●`).
      - **Each theme row is a drop target**: dragging an image file onto a theme row highlights the row border in the accent color and drops the image straight onto that theme's wallpaper shelf (copying, selecting, and applying it).
    - **Right Detail Pane:**
      - Top header: Theme title, mode/accent metadata, `Apply Theme` primary button (or `Active` pill when already active + `Re-apply` option), and `Delete Theme` button for custom themes (with confirmation).
      - Hero 16:9 preview card of the currently selected wallpaper for that theme, plus a compact swatch bar (`bg`, `fg`, `red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple`).
      - **Per-Theme Wallpaper Shelf:** Horizontal/wrapping grid of thumbnail cards for that theme's wallpapers (default first, then user-added), plus a `+ Drop Wallpaper` card (accepts drag-and-drop AND click-to-browse via `NSOpenPanel`).
        - Clicking a wallpaper thumbnail selects it for that theme: if this theme is currently active, immediately applies the wallpaper via `bin/themes --only wallpaper <id>` (fast, zero terminal flash!); if browsing an inactive theme, updates its selected wallpaper and preview so clicking `Apply Theme` uses it (or offers double-click / `"Set Wallpaper"` to apply immediately).
        - Hovering a user-added wallpaper reveals a small remove (`×`) button; built-in defaults have a `Default` badge and cannot be removed.
      - **Create Theme from Wallpaper Drop Zone / Sheet:**
        - Dropping an image onto the dedicated `"Create Theme from Wallpaper"` drop zone (or choosing a file via `+`) runs `WallpaperPaletteExtractor` off the main thread and opens a clean creation sheet displaying:
          - Wallpaper preview
          - Editable theme name (pre-filled from cleaned image filename, e.g. `mountain-sunset.jpg` → `"Mountain Sunset"`)
          - `Dark` / `Light` segmented toggle (re-synthesizes palette instantaneously)
          - Selectable primary accent dot (pre-selected by extractor, overridable among the 7 semantic hues)
          - Live mini terminal + UI preview bar using the extracted palette
          - `Cancel` and `Save & Apply` buttons
      - **Live Apply Status Bar:** Compact footer strip showing real-time per-target pills (`ghostty`, `rex`, `cli`, `vscode`, `chrome`, `antigravity`, `apps`, `wallpaper`) driven by `bin/themes --json-events`, turning green (`✓`), amber (`!`), or red (`✗`) as each target completes.

---

## 6. What's Left to the Builder

- Exact SwiftUI spacing, corner radii, thumbnail downsampling/caching (`NSCache<NSURL, NSImage>`), and hover micro-interactions inside `ThemesView` and `CreateThemeSheet`.
- Exact OKLCH math helper implementation and k-means++ convergence parameters (so long as extraction is deterministic, fast, and meets WCAG contrast floors tested in `CoreThemesTests`).
- Slug collision handling when generating a custom theme ID (e.g. `custom-ocean-mist`, `custom-ocean-mist-2`, never colliding with built-in IDs).
- Updating `CoreAppTests` for the updated menu items (`Themes`, `Settings` without ellipsis, count = 5) and adding comprehensive `CoreThemesTests` + sandboxed `tests/install.test.sh` coverage for `user-themes.json` merging and shelf selection.
- Rebuilding and installing `/Applications/Core.app` via `bash apps/build-app.sh Core --release --install` once tests pass.
