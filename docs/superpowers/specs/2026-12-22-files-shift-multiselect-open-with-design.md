# Files Shift Multi-Select & Open With Design

**Date:** 2026-12-22
**Status:** Approved

## Intent & Why

Two usability gaps in `apps/Files`:
1. Holding `Shift` to multi-select items (via `Shift+Click` or `Shift+Up/Down`) fails to select ranges reliably.
2. Right-clicking a file lacks a Finder-style **Open With** submenu to launch files in non-default apps or pick another application.

## Goals / Non-Goals / Constraints

- **Goals:**
  - Finder-accurate `Shift+Click`, `⌘+Shift+Click`, `⌘+Click`, and `Shift+Up/Down` multi-selection in `TreeBrowserView`.
  - Clicking empty space below rows clears selection without interfering with row clicks.
  - Native right-click **Open With ▸** submenu on files and packages (`!entry.isExpandable`), supporting both single-file and multi-file selections, with `<Default App> (default)`, alphabetical compatible apps with 16×16 icons, duplicate dev-build deduplication, version disambiguation, and **Other…** (`NSOpenPanel` in `/Applications`).
  - Zero LaunchServices IPC during SwiftUI body evaluation, hover, or scrolling.
- **Non-Goals:**
  - Setting system-wide default handlers ("Always Open With") or showing Open With on regular folders.
  - Multi-file drag item providers beyond existing single-URL drag.
- **Constraints:**
  - Swift 6 / macOS 15+ (`apps/Files`), zero SwiftUI `@State` macros (macOS 27 CommandLineTools build compatibility).
  - Keep `.onDrag`, `.onDrop`, disclosure chevrons, inline rename (`InlineRenameField`), scrollbars, and multi-pane zoom/drag intact.

## Approaches

1. **Selected — Anchor/Cursor `TabModel` + Pane-Level AppKit Mouse & Lazy `NSMenu` Bridge:**
   - Separate `selectionAnchorID` and `lastSelectedID` (cursor) on `TabModel`, add `moveSelection(delta:extending:)`, and scroll only via explicit keyboard/reveal scroll requests.
   - Replace conflicting outer `.onTapGesture` + row `.simultaneousGesture` with a single pane-level AppKit mouse monitor + lightweight row frame registry (`hitTest -> nil`) reading `NSEvent.modifierFlags` directly at `mouseDown` and presenting a native AppKit `NSMenu` on right-click (`Control+Click` included).
   - Extract pure `OpenWithResolver` in `FilesCore` (deduplication, version disambiguation, multi-file intersection) and populate **Open With ▸** lazily in `NSMenuDelegate.menuNeedsUpdate(_:)`.
2. **Rejected — Pure SwiftUI `.simultaneousGesture` + SwiftUI `.contextMenu`:**
   - SwiftUI `.contextMenu { Menu("Open With") { ... } }` evaluates eagerly twice per visible row on every render/hover on macOS 27 (causing LaunchServices spam), lacks reliable 16×16 menu icons, does not select the right-clicked row on menu open, and relies on global `NSEvent.modifierFlags` at `mouseUp`.

## Verification Plan

- Unit tests in `apps/Files/Tests/FilesCoreTests/FilesCoreTests.swift` covering `TabModel` Shift/Cmd click & arrow range selection (extend, shrink, reverse past anchor, stale anchor fallback, reload pruning, selectAll) and `OpenWithResolver` (default promotion, deduplication preferring `/Applications`, version disambiguation, multi-file intersection).
- Run `(cd apps/Files && swift test)`, `bash tests/run-all.sh`, and `bash apps/build-app.sh Files --release --install`.
