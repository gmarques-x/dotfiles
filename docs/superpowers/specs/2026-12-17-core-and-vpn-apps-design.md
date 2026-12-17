# Core & VPN Native macOS Apps in `dotfiles` — Design Spec

## Intent & Why

Bring the two utility apps (`ArCore` and `ArVPN`) from `~/Developer/project-argon` directly into `~/Developer/dotfiles` as standalone, native macOS apps named **Core** (`Core.app`) and **VPN** (`VPN.app`), built and installed automatically by `install.sh`.

Both apps must have zero Argon branding, zero custom Argon/Zen theming, and feel like stock macOS utilities with native SwiftUI/AppKit chrome, native `NSMenu` menu bar dropdowns, and fresh macOS-style icons. **Core** is focused strictly on replacing Hyperkey, Rectangle, Thor, and BetterCmdTab while keeping automatic macOS shortcut conflict resolution active silently under the hood.

## Goals, Non-Goals & Anti-Goals

### Goals
- **Standalone Swift packages in `dotfiles`**: `apps/Core` and `apps/VPN`, with zero dependency on `ArKit` or `~/Developer/project-argon`.
- **Clean naming & identity**:
  - `Core.app` (`com.dotfiles.core`), helper `CoreHIDGuard` (`com.dotfiles.core.hidguard`), config `~/.config/core/config.json`, conflict defaults key `com.dotfiles.core.disabledMacOSShortcuts`.
  - `VPN.app` (`com.dotfiles.vpn`), config `~/.config/vpn/config.json`, profiles `~/.config/vpn/profiles/` (`0600`), optional seamless helper `/usr/local/libexec/vpn-wg-helper` + `/etc/sudoers.d/vpn`.
- **Native macOS UI**:
  - Standard macOS `NSWindow` titlebars (no custom chrome/traffic-light hacking), SwiftUI `NavigationSplitView` sidebars, grouped `Form` (`.formStyle(.grouped)`), native `Toggle`, `Picker`, `Stepper`, `Button`, `TextField`, `SecureField`, native `.regularMaterial` / `.hudWindow` overlays, and semantic system colors that follow macOS Light/Dark mode and system accent color automatically.
  - Native `NSMenu` status bar menus with standard macOS section headers, icons, and keyboard equivalents.
- **Focused Core feature set**:
  - Keep **Hyperkey** (Caps Lock → ⌃⌥⇧⌘ + quick-tap + `CoreHIDGuard` crash-safe HID remap).
  - Keep **Window Manager** (Rectangle replacement: halves, quarters, thirds, maximize/center/resize/undo, multi-display, desktop move, drag-to-snap with native overlay).
  - Keep **App Launcher** (Thor replacement: global hotkeys to launch/focus/hide apps).
  - Keep **Window Switcher** (BetterCmdTab replacement: ⌘Tab live window thumbnails HUD across desktops/minimized/windowless apps).
  - Keep **Automatic macOS shortcut conflict resolution** under the hood (`SystemShortcutConflictResolver`, `MacOSShortcutReconciliationService`, `Core --restore-shortcuts`, clean restore on quit, plus an enable/restore toggle in **General**).
- **Fresh macOS-style icons**:
  - CoreGraphics-generated macOS squircle `.icns` icons for `Core.app` and `VPN.app`, plus crisp 18×18pt template menu bar icons (no periodic table, no `18`, no `Ar`).
- **Dotfiles installer integration**:
  - Shared `apps/build-app.sh` builds, generates icons, signs (reusing `"Dotfiles Local"` keychain identity if present or ad-hoc fallback, plus `--make-cert`), and atomically installs `/Applications/Core.app` and `/Applications/VPN.app`.
  - `install.sh` builds & installs both apps (skippable via `DOTFILES_SKIP="... apps ..."`), adds manual permission reminders for `Core.app`, and `--uninstall` cleanly restores shortcuts, quits, and removes `/Applications/Core.app` and `/Applications/VPN.app`.

### Non-Goals
- No `ArThemes` window, `arthemes://` URL scheme, wallpaper preview, or theme-switching UI in either app.
- No **macOS** passthrough shortcuts tab (`SettingsMacOSTab`) in **Core**.
- No `ArFiles`, `ArText`, or `ArKit` vendoring.
- No pre-built binaries committed to git.

### Anti-Goals
- Any leftover `Argon`, `ArCore`, `ArVPN`, `ArKit`, `ArThemes`, `18 / Ar`, `com.arsuite.*`, or `com.argoncore.*` branding in UI strings, bundle IDs, menus, icons, or package names.
- Custom non-native window chrome or hardcoded non-system color palettes inside either app.

## Approaches Considered

1. **Approach A (Selected) — Two self-contained native Swift packages (`apps/Core` & `apps/VPN`) with pure native SwiftUI/AppKit UI**
   - Drops `ArKit` completely and rewrites the UI layers using stock macOS SwiftUI controls (`NavigationSplitView`, grouped `Form`, system materials/colors) while porting the battle-tested engine/core modules (`Config`, `EventEngine`, `Hyperkey`, `Windows`, `Launcher`, `Switcher`, `VPNCore`) and their unit tests.
   - *Tradeoff*: Rewriting the SwiftUI views takes more work than restyling `ArKit`, and first-time `install.sh` compiles the Swift packages (~30–60s), but both apps are 100% self-contained and match macOS default style natively.
2. **Approach B (Rejected) — Vendor a stripped shared `SharedUI` package based on `ArKit`**
   - Faster port, but preserves custom non-native controls (`ArToggle`, `ArCard`, `ArWindowHeader`) instead of default macOS styling and adds an extra shared package to maintain.
3. **Approach C (Rejected) — Pre-built `.app` artifacts**
   - Bloats the git repository with Mach-O binaries or requires an external release pipeline.

## Detailed Design

### 1. Repository Layout

```
apps/
  build-app.sh              # Build, icon-gen, code-sign & install Core.app / VPN.app
  Core/
    Package.swift           # CoreConfig, CoreEventEngine, CoreHyperkey, CoreWindows,
                            # CoreLauncher, CoreSwitcher, CoreUI, CoreHIDGuard, Core
    scripts/generate-icon.swift
    Sources/
      CoreConfig/           # CoreConfiguration, ConfigStore (~/.config/core/config.json),
                            # KeyShortcut, KeyboardLayoutResolver, WindowAction
      CoreEventEngine/      # EventPipeline, EventTapController, EventTypes
      CoreHyperkey/         # HIDGuardSupport, HIDKeyMapper, HyperkeyController, HyperkeyStateMachine
      CoreHIDGuard/         # main.swift (crash-safe HID remap cleanup daemon)
      CoreWindows/          # WindowManager, WindowGeometry, WindowUndoStack, DragSnapDetector,
                            # DesktopMover, SnapPreviewOverlay (native material/accent),
                            # SymbolicHotkeysReader, SystemShortcutConflictResolver,
                            # MacOSShortcutReconciliationService
      CoreLauncher/         # AppLauncherController, LauncherDecisionEngine
      CoreSwitcher/         # SwitcherController, SwitcherModel, WindowDiscoveryService,
                            # WindowThumbnailCache, PrivateWindowSPI,
                            # SwitcherHUDPanel & SwitcherHUDView (native .hudWindow material)
      CoreUI/               # AppDelegate, CoreCLI (--restore-shortcuts), CoreStatusMenu,
                            # MenuBarIconRenderer, PermissionsMonitor, HUDToastPanel,
                            # ShortcutRecorderView, SnapGlyphView, SettingsView + 6 native tabs
      CoreApp/              # main.swift
    Tests/                  # Full unit test suites for all Core modules
  VPN/
    Package.swift           # VPNCore, VPNUI, VPN
    scripts/generate-icon.swift
    Sources/
      VPNCore/              # VPNModels, VPNProfileStore (~/.config/vpn/), WireGuardBackend,
                            # WireGuardConfigParser, WireGuardDumpParser,
                            # OpenSSLProfileDecryptor, ProcessRunner, SeamlessHelperInstaller
      VPNUI/                # AppDelegate, VPNStatusMenu, VPNMenuBarIconRenderer,
                            # VPNManagerWindowView (native), EncryptedImportDialogView (native)
      VPNApp/               # main.swift
    Tests/                  # Full unit test suite for VPNCore
```

### 2. Core (`Core.app`) Details
- **Menu Bar**:
  - 18×18pt template vector icon representing a clean 2×2 window-grid / command badge (`isTemplate = true`).
  - Native `NSMenu`:
    - Section header: `Core — Active` / `Paused` / `Config Error`
    - Module checkmarks: `Hyperkey`, `Window Manager`, `App Launcher`, `Window Switcher`
    - Separator
    - `Settings…` (⌘,), `Reload Config` (⌘R), `Launch at Login`
    - Separator
    - `Quit Core` (⌘Q)
- **Settings Window** (native `NSWindow` + SwiftUI `NavigationSplitView` + `.formStyle(.grouped)`):
  - **General**: Engine status, Launch at Login, Auto-disable conflicting macOS shortcuts toggle (plus count & "Restore Disabled Shortcuts" button when any are currently disabled), Config file path + Open/Reload/Reset Defaults.
  - **Hyperkey**: Enable toggle, Caps Lock remap behavior, Quick-Tap action picker (`None`, `Escape`, `Toggle Caps Lock`), Quick-Tap threshold slider/stepper.
  - **Windows**: Enable toggle, Drag-to-Snap toggle, Window Gap stepper, searchable grouped shortcut list with native `ShortcutRecorderView` & `SnapGlyphView`.
  - **Launcher**: Enable toggle, app list with app icon, shortcut recorder, Toggle-Hide toggle, Add App (`NSOpenPanel`) & Remove buttons (Finder kept persistent).
  - **Switcher**: Enable toggle, include other desktops / minimized / hidden / windowless apps toggles, show app icons toggle, thumbnail width & max columns steppers.
  - **Permissions**: Accessibility (required) and Screen Recording (optional, for live thumbnails) status rows with direct "Open System Settings" buttons and Refresh.
- **Overlays**:
  - `SwitcherHUDPanel` & `SwitcherHUDView`: Native `.regularMaterial` background, standard SF font, `.accentColor` selection highlight, clean header (`Window Switcher` + window count) and footer hints.
  - `SnapPreviewOverlay`: Native `NSVisualEffectView` (`.hudWindow`) with `NSColor.controlAccentColor` border/tint and system label pill.
  - `HUDToastPanel`: Native `.regularMaterial` capsule/rounded card with SF Symbol tone icon and native buttons.
- **Under-the-hood conflict resolution**:
  - `MacOSShortcutReconciliationService` runs on launch, config change, and hot-reload when `general.autoDisableConflictingMacOSShortcuts` is `true`, disabling only conflicting macOS symbolic hotkeys and restoring them cleanly on quit or via `Core --restore-shortcuts`.
  - `MacOSPassthroughShortcut` UI tab is omitted (internal conflict checks only track shortcuts owned by Core's 4 modules).

### 3. VPN (`VPN.app`) Details
- **Menu Bar**:
  - 18×18pt template shield icon reflecting `disconnected` / `connecting` / `connected` / `error` states.
  - Native `NSMenu`:
    - Section header: `VPN — Disconnected` / `Connected` / etc.
    - Active tunnel IP, `utun`, duration, and live RX/TX + handshake telemetry subtitle
    - Primary `Connect <Profile>` / `Disconnect <Profile>` item
    - `Profiles` section with checkmarked profiles and protocol/routing/endpoint subtitles
    - `Import Profile…` (⌘I), `Settings…` (⌘,), `Quit VPN` (⌘Q)
- **Settings / Manager Window** (native `NSWindow` + SwiftUI `NavigationSplitView` + `.formStyle(.grouped)`):
  - **Profiles**: Live connection status card + Connect/Disconnect button, profile list with rename, delete, export/reveal, and `Import Profile…` toolbar button (`.conf` and OpenSSL `.conf.enc`).
  - **WireGuard**: Toolchain status (`wg`, `wg-quick`, `wireguard-go`, `bash`), Seamless Mode helper install/uninstall (`/usr/local/libexec/vpn-wg-helper` + `/etc/sudoers.d/vpn`).
  - **General**: Launch at Login, Auto-connect last profile, Disconnect on Quit, Config folder path.
- **Encrypted Import Dialog**:
  - Standard native macOS modal `NSWindow` with grouped `Form` (`Profile Name`, `OpenSSL Passphrase`, native `Cancel` and default-action `Decrypt & Import` buttons).

### 4. macOS-Style App Icons
- **`Core.app` (`apps/Core/scripts/generate-icon.swift`)**: Standard macOS squircle with subtle drop shadow, clean slate-indigo vertical gradient (`#3B4C66` → `#1E2634`), inner top highlight bevel, and a crisp layered white/translucent **window-grid + command/hyper core** geometric glyph.
- **`VPN.app` (`apps/VPN/scripts/generate-icon.swift`)**: Standard macOS squircle with subtle drop shadow, clean macOS blue-to-teal gradient (`#2196F3` → `#0D6E9E`), inner top highlight bevel, and a crisp layered white **shield + keyhole** glyph.

### 5. Build Script & `install.sh` Integration
- `apps/build-app.sh <Core|VPN> [--debug|--release] [--install] [--sign-identity <name>] [--make-cert]`
  - Builds via `swift build -c <config>`, runs `scripts/generate-icon.swift`, writes `Info.plist` (`LSUIElement = true`, `LSMinimumSystemVersion = 15.0`), signs `CoreHIDGuard` and the `.app` bundle using `"Dotfiles Local"` if present (or ad-hoc `-`), verifies with `codesign --verify --deep --strict`, and atomically installs via `ditto` into `/Applications/<App>.app`.
- `install.sh`:
  - Adds a native-apps build & install step (skippable via `DOTFILES_SKIP="... apps ..."`), running `apps/build-app.sh Core --release --install` and `apps/build-app.sh VPN --release --install` (also adds a manual action reminder to grant Accessibility / Screen Recording to `Core.app`).
  - `--uninstall`: runs `/Applications/Core.app/Contents/MacOS/Core --restore-shortcuts` if present, quits running `com.dotfiles.core` / `com.dotfiles.vpn`, and removes `/Applications/Core.app` and `/Applications/VPN.app`.
- `.gitignore`: ignores `apps/*/.build/` and `apps/*/build/`.

### 6. Verification
- `swift test` passes with exit `0` in both `apps/Core` and `apps/VPN`.
- `apps/build-app.sh Core --release` and `apps/build-app.sh VPN --release` build, generate `.icns`, and pass `codesign --verify --deep --strict`.
- `bash tests/run-all.sh` passes with exit `0`, including syntax checks for `apps/build-app.sh` and both `generate-icon.swift` scripts, plus sandboxed fixture tests verifying zero Argon branding and `install.sh` wiring.
