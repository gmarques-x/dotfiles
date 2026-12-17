# Core & VPN Native macOS Apps Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add two self-contained, Argon-free native macOS SwiftUI/AppKit apps (`Core.app` and `VPN.app`) with macOS-style icons and `install.sh` build/install/uninstall integration into `~/Developer/dotfiles`.

**Architecture:** Two independent Swift 6 packages under `apps/Core` and `apps/VPN` with zero `ArKit` or `project-argon` dependency. Both reuse the proven engine/core modules from `~/Developer/project-argon` (with `Core` trimmed to Hyperkey, Windows/Rectangle, Launcher/Thor, Switcher/BetterCmdTab, and silent under-the-hood macOS shortcut conflict resolution) paired with native macOS SwiftUI (`NavigationSplitView`, grouped `Form`, system materials/colors) and native `NSMenu` status menus. A shared `apps/build-app.sh` builds, generates `.icns` icons, code-signs, and atomically installs both `.app` bundles during `install.sh`.

**Tech Stack:** Swift 6.0 / SwiftPM (`macOS 15+`), SwiftUI, AppKit, CoreGraphics, IOKit, Carbon, ScreenCaptureKit, ServiceManagement, Bash 3.2 (`install.sh`, `apps/build-app.sh`, `tests/`).

**Spec:** `docs/superpowers/specs/2026-12-17-core-and-vpn-apps-design.md`

## Global Constraints

- Minimum platform: macOS 15.0 (`platforms: [.macOS(.v15)]`, `LSMinimumSystemVersion = 15.0`).
- Zero dependency on `ArKit` or `~/Developer/project-argon`; zero `Argon`, `ArCore`, `ArVPN`, `ArKit`, `ArThemes`, `18 / Ar`, `com.arsuite.*`, or `com.argoncore.*` branding anywhere under `apps/`.
- Exact identities:
  - **Core**: app `Core.app`, bundle ID `com.dotfiles.core`, helper `CoreHIDGuard` (`com.dotfiles.core.hidguard`), config `~/.config/core/config.json`, conflict defaults key `com.dotfiles.core.disabledMacOSShortcuts`.
  - **VPN**: app `VPN.app`, bundle ID `com.dotfiles.vpn`, config `~/.config/vpn/config.json`, profiles `~/.config/vpn/profiles/` (`0600`), seamless helper `/usr/local/libexec/vpn-wg-helper`, sudoers `/etc/sudoers.d/vpn`.
- Native macOS UI only: standard `NSWindow` titlebar, SwiftUI `NavigationSplitView` + `.formStyle(.grouped)`, system colors/materials (`.regularMaterial` / `.hudWindow`), automatic Light/Dark mode and system accent color, native `NSMenu` status bar menus.
- Bash 3.2 compatibility for all shell scripts; `bash tests/run-all.sh` passes with exit `0`; never mutate real `~`, `/Applications`, or live macOS `defaults` in fixture tests.

## Review Focus

1. **Corrupt or missing `~/.config/core/config.json` or `~/.config/vpn/config.json`** — apps must load defaults cleanly without crashing, surface a readable error notice, and never overwrite a broken config file until the user fixes it or resets defaults (pinned in Task 1 `VPNCoreTests` and Task 2 `CoreConfigTests`).
2. **Legacy or unknown JSON keys in `config.json` (e.g. `themesShortcut` or removed space-switch actions)** — `CoreConfiguration` decoder must ignore unknown keys cleanly rather than failing to decode (pinned in Task 2 `CoreConfigTests`).
3. **VPN interface / `utun` validation & OpenSSL profile decryption errors** — `SeamlessHelperInstaller` must reject path traversal (`..`), overly long interface names (>15 chars), and malformed `utun` names; wrong passphrases must surface a clean inline error without altering the `.conf.enc` file (pinned in Task 1 `VPNCoreTests`).
4. **Core crash-safe cleanup & macOS shortcut restoration** — `Core --restore-shortcuts` and clean quit must restore all auto-disabled macOS symbolic hotkeys and prune stale records; `CoreHIDGuard` must be signed and placed in `Contents/Helpers/CoreHIDGuard` (pinned in Task 3 `CoreAppTests` and Task 4 build verification).
5. **Sandboxed `install.sh` / `--uninstall` without touching real `/Applications`** — `install.sh` app install/uninstall helpers must respect `DOTFILES_SKIP="... apps ..."` and path seams (`APPS_INSTALL_DIR` / `BUILD_APP_BIN`) so fixture tests never mutate `/Applications` (pinned in Task 4 `tests/install.test.sh`).

---

### Task 1: Standalone `apps/VPN` Native macOS Package & Icon

**Files:**
- Create: `apps/VPN/Package.swift`
- Create: `apps/VPN/scripts/generate-icon.swift`
- Create: `apps/VPN/Sources/VPNCore/{VPNPaths,VPNModels,VPNProfileStore,WireGuardConfigParser,WireGuardDumpParser,OpenSSLProfileDecryptor,ProcessRunner,SeamlessHelperInstaller,WireGuardBackend,VPNConnectionManager}.swift`
- Create: `apps/VPN/Sources/VPNUI/{AppDelegate,VPNStatusMenu,VPNMenuBarIconRenderer,VPNManagerWindowView,EncryptedImportDialogView}.swift`
- Create: `apps/VPN/Sources/VPNApp/main.swift`
- Test: `apps/VPN/Tests/VPNCoreTests/VPNCoreTests.swift`

**Interfaces:**
- Produces: SwiftPM executable `VPN`, libraries `VPNCore` & `VPNUI`, icon generator `apps/VPN/scripts/generate-icon.swift <output.icns>`.
- Key paths/constants: `VPNPaths.appConfigDirectory(slug: "vpn")`, `SeamlessHelperInstaller.helperPath == "/usr/local/libexec/vpn-wg-helper"`, `SeamlessHelperInstaller.sudoersPath == "/etc/sudoers.d/vpn"`.

- [ ] **Step 1: Create `apps/VPN/Package.swift` and `VPNCore` sources**

Port all files from `~/Developer/project-argon/ArVPN/Sources/ArVPNCore/` into `apps/VPN/Sources/VPNCore/`:
- Replace `import ArKit` with a local `VPNPaths.swift` (`appConfigDirectory(slug: "vpn")` honoring `XDG_CONFIG_HOME` / `~/.config/vpn`, plus `prettyPath(_:)`).
- Rename `arvpn` → `vpn`, `ArVPN` → `VPN`, `com.arsuite.vpn` → `com.dotfiles.vpn`, `/usr/local/libexec/arvpn-wg-helper` → `/usr/local/libexec/vpn-wg-helper`, `/etc/sudoers.d/arvpn` → `/etc/sudoers.d/vpn`.

- [ ] **Step 2: Implement native macOS `VPNUI` & `VPNApp`**

Port & rewrite `apps/VPN/Sources/VPNUI/`:
- `AppDelegate.swift`: remove `ArKit`, `ArThemeStore`, `ArWindowChrome`, `openArThemes()`, `arthemes://`; use standard `NSWindow` with native titlebar (`win.title = "VPN"`), tooltips `"VPN — ..."`.
- `VPNStatusMenu.swift`: native `NSMenu(title: "VPN")`, header `"VPN — \(status)"`, `"Quit VPN"`, clean WireGuard profile list & telemetry subtitles.
- `VPNMenuBarIconRenderer.swift`: crisp 18×18pt template shield icon reflecting `disconnected`/`connecting`/`connected`/`error`.
- `VPNManagerWindowView.swift`: native SwiftUI `NavigationSplitView` sidebar (`Profiles`, `WireGuard`, `General`) + grouped `Form` (`.formStyle(.grouped)`), native `.borderedProminent` / `.bordered` buttons, live telemetry, Seamless Mode controls, Launch at Login / Auto-connect / Disconnect on Quit toggles; no Argon appearance/themes section.
- `EncryptedImportDialogView.swift`: native macOS modal form (`Form` with `.formStyle(.grouped)`, `TextField`, `SecureField`, native `Cancel` + `.borderedProminent` `Decrypt & Import`).
- `apps/VPN/Sources/VPNApp/main.swift`: launches `NSApplication` with `AppDelegate` and `.accessory` activation policy.

- [ ] **Step 3: Create macOS-style icon generator `apps/VPN/scripts/generate-icon.swift`**

CoreGraphics squircle icon (no `18`, no `Ar`, no periodic table): macOS blue-to-teal vertical gradient (`#2196F3` → `#0D6E9E`), soft drop shadow, subtle inner bevel highlight, crisp white layered shield with keyhole cutout, exported via `iconutil -c icns`.

- [ ] **Step 4: Port and expand `apps/VPN/Tests/VPNCoreTests/VPNCoreTests.swift`**

Include all existing `ArVPNCoreTests` plus assertions pinning:
- `VPNProfileStore()` defaults to `~/.config/vpn/config.json` and recovers cleanly with error message on corrupt JSON.
- `SeamlessHelperInstaller.helperPath == "/usr/local/libexec/vpn-wg-helper"`, `sudoersPath == "/etc/sudoers.d/vpn"`, and validation rejects `..`, >15-char names, and invalid `utun` names.
- Rendered helper script contains zero `ArVPN`/`arvpn` references.

- [ ] **Step 5: Run `swift test` and icon generator check**

Run: `cd apps/VPN && swift test && swiftc -parse scripts/generate-icon.swift`
Expected: All `VPNCoreTests` pass with exit `0` and `generate-icon.swift` parses cleanly.

---

### Task 2: `apps/Core` Engine Modules & Unit Tests

**Files:**
- Create: `apps/Core/Package.swift`
- Create: `apps/Core/Sources/CoreConfig/{CoreConfiguration,ConfigStore,KeyboardLayoutResolver,KeyShortcut,WindowAction}.swift`
- Create: `apps/Core/Sources/CoreEventEngine/{EventPipeline,EventTapController,EventTypes}.swift`
- Create: `apps/Core/Sources/CoreHyperkey/{HIDGuardSupport,HIDKeyMapper,HyperkeyController,HyperkeyStateMachine}.swift`
- Create: `apps/Core/Sources/CoreHIDGuard/main.swift`
- Create: `apps/Core/Sources/CoreWindows/{DesktopMover,DragSnapDetector,MacOSShortcutReconciliationService,SnapPreviewOverlay,SymbolicHotkeysReader,SystemShortcutConflictResolver,WindowGeometry,WindowManager,WindowUndoStack}.swift`
- Create: `apps/Core/Sources/CoreLauncher/{AppLauncherController,LauncherDecisionEngine}.swift`
- Create: `apps/Core/Sources/CoreSwitcher/{PrivateWindowSPI,SwitcherController,SwitcherHUDPanel,SwitcherHUDView,SwitcherModel,WindowDiscoveryService,WindowThumbnailCache}.swift`
- Test: `apps/Core/Tests/{CoreConfigTests,CoreEventEngineTests,CoreHyperkeyTests,CoreWindowsTests,CoreLauncherTests,CoreSwitcherTests}/*.swift`

**Interfaces:**
- Consumes: macOS system frameworks (`Carbon`, `IOKit`, `ScreenCaptureKit`, `AppKit`, `SwiftUI`).
- Produces: Libraries `CoreConfig`, `CoreEventEngine`, `CoreHyperkey`, `CoreWindows`, `CoreLauncher`, `CoreSwitcher`, and executable `CoreHIDGuard`.
- Key types: `CoreConfiguration`, `GeneralConfig(launchAtLogin:autoDisableConflictingMacOSShortcuts:)` (no `themesShortcut`), `ConfigStore` (`~/.config/core/config.json`), `CoreDefaultsKeys.disabledMacOSShortcutsKey == "com.dotfiles.core.disabledMacOSShortcuts"`, `MacOSShortcutReconciliationService` (auto-disables conflicting macOS symbolic hotkeys under the hood & restores on quit).

- [ ] **Step 1: Create `apps/Core/Package.swift` and port `CoreConfig`, `CoreEventEngine`, `CoreHyperkey`, `CoreHIDGuard`, `CoreLauncher`**

- Rename modules/types cleanly (`ArConfig` → `CoreConfig`, `ArConfiguration` → `CoreConfiguration`, `ArEventEngine` → `CoreEventEngine`, `ArHyperkey` → `CoreHyperkey`, `ArHIDGuard` → `CoreHIDGuard`, `ArLauncher` → `CoreLauncher`).
- Remove `GeneralConfig.themesShortcut` and `ArLegacyDefaultsMigration`; keep `ConfigStore` watching `~/.config/core/config.json` and ignoring unknown JSON keys on decode.
- Update logger subsystems/queues to `com.dotfiles.core`.

- [ ] **Step 2: Port `CoreWindows` with native `SnapPreviewOverlay` and under-the-hood conflict resolution**

- Remove `ArKit` dependency and `MacOSPassthroughShortcut` UI passthrough shortcuts; simplify `SystemShortcutConflictResolver` and `MacOSShortcutReconciliationService` to track conflicts for Core's 4 modules (`Windows`, `Launcher`, `Switcher`) and store disabled records under `com.dotfiles.core.disabledMacOSShortcuts`.
- Rewrite `SnapPreviewOverlay.swift` using native `NSVisualEffectView` (`.hudWindow`, `.behindWindow`) + `NSColor.controlAccentColor` border/tint and a native rounded capsule `NSTextField` label (automatic Light/Dark mode, zero `ArThemeStore`).

- [ ] **Step 3: Port `CoreSwitcher` with native `SwitcherHUDPanel` & `SwitcherHUDView`**

- Remove `ArKit` and `ArThemeStore` from `SwitcherHUDPanel.swift`, `SwitcherHUDView.swift`, and `SwitcherModel.swift`.
- Style `SwitcherHUDView` with `.regularMaterial` rounded surface, standard SF Pro typography, `"Window Switcher"` header + window count, `.accentColor` selected card ring/tint, and clean system-styled keyboard hint pills in the footer.
- Let `SwitcherHUDPanel` inherit system appearance automatically (no manual `ArThemeStore` appearance observation).

- [ ] **Step 4: Port and run all 6 engine test targets**

Port `CoreConfigTests`, `CoreEventEngineTests`, `CoreHyperkeyTests`, `CoreWindowsTests`, `CoreLauncherTests`, `CoreSwitcherTests` (including tests verifying unknown JSON keys decode cleanly and corrupt JSON surfaces `lastLoadError`).
Run: `cd apps/Core && swift test --filter "CoreConfigTests|CoreEventEngineTests|CoreHyperkeyTests|CoreWindowsTests|CoreLauncherTests|CoreSwitcherTests"`
Expected: All 6 test suites pass with exit `0`.

---

### Task 3: `apps/Core` Native UI, CLI, App Entrypoint, Icon & `CoreAppTests`

**Files:**
- Create: `apps/Core/Sources/CoreUI/{AppDelegate,CoreCLI,CoreStatusMenu,HUDToastPanel,MenuBarIconRenderer,PermissionsMonitor,ShortcutRecorderView,SnapGlyphView,SettingsView,SettingsGeneralTab,SettingsHyperkeyTab,SettingsWindowsTab,SettingsLauncherTab,SettingsSwitcherTab,SettingsPermissionsTab}.swift`
- Create: `apps/Core/Sources/CoreApp/main.swift`
- Create: `apps/Core/scripts/generate-icon.swift`
- Test: `apps/Core/Tests/CoreAppTests/CoreAppTests.swift`

**Interfaces:**
- Consumes: All 6 libraries from Task 2 (`CoreConfig`, `CoreEventEngine`, `CoreHyperkey`, `CoreWindows`, `CoreLauncher`, `CoreSwitcher`).
- Produces: Library `CoreUI`, executable `Core`, and icon generator `apps/Core/scripts/generate-icon.swift <output.icns>`.

- [ ] **Step 1: Implement `CoreCLI`, `MenuBarIconRenderer`, `PermissionsMonitor`, `CoreStatusMenu`, `HUDToastPanel`, `SnapGlyphView`, `ShortcutRecorderView`**

- `CoreCLI.swift`: `--restore-shortcuts` and `-h`/`--help` with `Core` branding.
- `MenuBarIconRenderer.swift`: crisp 18×18pt template CoreGraphics mark (clean rounded square with 2×2 window-snap / command grid, `isTemplate = true`, zero `18 / Ar`).
- `CoreStatusMenu.swift`: native `NSMenu(title: "Core")` with `Core — Active/Paused/Config Error` header, 4 module toggles (`Hyperkey`, `Window Manager`, `App Launcher`, `Window Switcher`), `Settings…` (⌘,), `Reload Config` (⌘R), `Launch at Login`, `Quit Core` (⌘Q) — no `Themes…` item.
- `HUDToastPanel.swift`: native `.regularMaterial` floating pill with SF Symbol icon (`info.circle.fill`, `checkmark.circle.fill`, `exclamationmark.triangle.fill`, `xmark.octagon.fill`) and native buttons.
- `ShortcutRecorderView.swift` & `SnapGlyphView.swift`: native macOS styling using system colors (`.secondary`, `.accentColor`, `.quaternaryLabelColor`), zero `ArKit`.

- [ ] **Step 2: Implement native `SettingsView` and its 6 grouped-Form tabs + `AppDelegate` + `CoreApp/main.swift`**

- `SettingsTab`: `.general`, `.hyperkey`, `.windows`, `.launcher`, `.switcher`, `.permissions` (no `.macOS`, no `ArThemes`).
- `SettingsView.swift`: standard `NavigationSplitView` sidebar with `List(selection:)` + native `Label` rows and engine status footer.
- `SettingsGeneralTab.swift`: grouped `Form` with Startup (`Launch at Login`), Shortcut Conflicts (`Automatically disable conflicting macOS shortcuts` toggle + status/count + `Restore Disabled Shortcuts` button when any are disabled), Configuration (file path, `Open Config`, `Reload`, `Reset to Defaults…`).
- `SettingsHyperkeyTab.swift`, `SettingsWindowsTab.swift`, `SettingsLauncherTab.swift`, `SettingsSwitcherTab.swift`, `SettingsPermissionsTab.swift`: native `.formStyle(.grouped)` forms matching macOS System Settings conventions.
- `AppDelegate.swift`: removes `ArKit`, `ArThemeStore`, `ArThemes`, `GlobalThemesHotkeyHandler`, `arthemes://` URL scheme, `ArWindowChrome`; keeps `CoreHIDGuard` lookup in `Contents/Helpers/CoreHIDGuard`, all 4 core subsystems, under-the-hood `MacOSShortcutReconciliationService` (auto-disable on launch/change, clean restore on quit), and standard macOS `NSWindow` for Settings (`win.title = "Core Settings"`).

- [ ] **Step 3: Create macOS-style icon generator `apps/Core/scripts/generate-icon.swift`**

CoreGraphics squircle icon: macOS slate-indigo vertical gradient (`#3B4C66` → `#1E2634`), soft drop shadow, subtle inner bevel highlight, crisp white 2×2 window-layout & command-center geometric emblem, exported via `iconutil -c icns`.

- [ ] **Step 4: Port `apps/Core/Tests/CoreAppTests/CoreAppTests.swift` and run full `apps/Core` `swift test`**

Port `CoreCLI` (`--help`, `--restore-shortcuts`), `CoreStatusMenuController` (header, 4 module toggles, Settings, Reload Config, Launch at Login, Quit Core, zero Themes item), and `SettingsViewModel` tests.
Run: `cd apps/Core && swift test && swiftc -parse scripts/generate-icon.swift`
Expected: All test targets in `apps/Core` pass with exit `0`.

---

### Task 4: `apps/build-app.sh`, `install.sh` Integration, Docs & Full Verification

**Files:**
- Create: `apps/build-app.sh`
- Modify: `install.sh`
- Modify: `.gitignore`
- Modify: `README.md`
- Modify: `AGENTS.md`
- Modify: `tests/run-all.sh`
- Modify: `tests/install.test.sh`

**Interfaces:**
- Consumes: `apps/Core` and `apps/VPN` Swift packages and icon generators from Tasks 1–3.
- Produces: `apps/build-app.sh <Core|VPN> [--debug|--release] [--install] [--sign-identity <name>] [--make-cert]` (honoring `APPS_INSTALL_DIR` for sandboxed install destination), integrated into `install.sh` (`apps` stage / `DOTFILES_SKIP` token) and `--uninstall`.

- [ ] **Step 1: Write `apps/build-app.sh`**

Create Bash 3.2-compatible `apps/build-app.sh` adapted from `project-argon/scripts/build-app.sh`:
- Supports `Core` (`com.dotfiles.core`, extra helper `CoreHIDGuard` signed with `com.dotfiles.core.hidguard`, `LSUIElement = true`) and `VPN` (`com.dotfiles.vpn`, `LSUIElement = true`).
- Default local cert name `"Dotfiles Local"` (`DOTFILES_SIGN_IDENTITY` override, `--make-cert` supported, ad-hoc `-` fallback).
- Zero `ArKit_ArKit.bundle` requirement; runs `scripts/generate-icon.swift "$CONTENTS_DIR/Resources/AppIcon.icns"`.
- Signs, runs `codesign --verify --deep --strict`, and with `--install` quits running app by bundle ID and atomically installs via `ditto` to `${APPS_INSTALL_DIR:-/Applications}/${APP_NAME}.app`.

- [ ] **Step 2: Verify Release builds & signatures for both `Core.app` and `VPN.app`**

Run: `bash apps/build-app.sh Core --release && bash apps/build-app.sh VPN --release`
Expected: Both `apps/Core/build/Core.app` and `apps/VPN/build/VPN.app` build cleanly, generate `AppIcon.icns`, and pass `codesign --verify --deep --strict`.

- [ ] **Step 3: Integrate into `install.sh`, `.gitignore`, `README.md`, `AGENTS.md`**

- `install.sh`:
  - Add `BUILD_APP_BIN="${BUILD_APP_BIN:-$DOTFILES/apps/build-app.sh}"` and `APPS_INSTALL_DIR="${APPS_INSTALL_DIR:-/Applications}"` test seams.
  - Add helper `install_native_apps()` (builds & installs `Core` and `VPN` via `$BUILD_APP_BIN`, skippable via `DOTFILES_SKIP="... apps ..."`).
  - Add helper `uninstall_native_apps()` called during `run_uninstall()` (runs `$APPS_INSTALL_DIR/Core.app/Contents/MacOS/Core --restore-shortcuts` if executable, terminates `com.dotfiles.core` / `com.dotfiles.vpn` if running outside sandbox, removes `$APPS_INSTALL_DIR/Core.app` and `$APPS_INSTALL_DIR/VPN.app`).
  - Add manual action reminder for `Core.app` Accessibility (and optional Screen Recording for Window Switcher previews).
  - Document `apps` in `DOTFILES_SKIP` help text.
- `.gitignore`: ignore `apps/*/.build/` and `apps/*/build/`.
- `README.md` & `AGENTS.md`: document `apps/Core`, `apps/VPN`, `apps/build-app.sh`, and `apps` skip token.

- [ ] **Step 4: Update `tests/run-all.sh` and `tests/install.test.sh` and run full verification**

- `tests/run-all.sh`: add `apps/build-app.sh` to `bash -n`, add `apps/Core/scripts/generate-icon.swift` and `apps/VPN/scripts/generate-icon.swift` to `swiftc -parse`.
- `tests/install.test.sh`: add tests verifying:
  - `apps/Core/Package.swift`, `apps/VPN/Package.swift`, `apps/build-app.sh`, and both icon generators exist.
  - Zero `Argon`, `ArCore`, `ArVPN`, `ArKit`, `ArThemes`, `com.arsuite`, `com.argoncore` references exist under `apps/`.
  - Sandboxed `install_native_apps` invokes `$BUILD_APP_BIN` for `Core` and `VPN` with `--release --install` and respects `DOTFILES_SKIP="apps"`.
  - Sandboxed `uninstall_native_apps` invokes `Core --restore-shortcuts` and removes stubbed `Core.app` and `VPN.app` inside `$ROOT/Applications` (never touching real `/Applications`).
- Run: `bash tests/run-all.sh` and `cd apps/Core && swift test` and `cd apps/VPN && swift test`.
- Expected: All checks and Swift test suites pass with exit `0`.
