#!/usr/bin/env bash
# Configure Rex.app (com.superlogical.rex) to match Ghostty's Tokyo Night Storm
# look and feel: palette, JetBrains Mono 12 + font smoothing, opaque solid chrome,
# 24x20 padding, steady block cursor, copy-on-select, display-p3, left Option as Alt.
# Safe to run repeatedly; preserves any other user-created custom themes.
set -euo pipefail

DEFAULTS_BIN="${DEFAULTS_BIN:-defaults}"
PYTHON_BIN="${PYTHON_BIN:-python3}"
DOMAIN="${REX_DEFAULTS_DOMAIN:-com.superlogical.rex}"

# 1. Inject or update the exact Ghostty "TokyoNight Storm" custom theme in Workspace.customThemes
#    Uses `defaults export` + plistlib so NSData is never truncated by `defaults read`.
theme_hex="$( ("$DEFAULTS_BIN" export "$DOMAIN" - 2>/dev/null || true) | "$PYTHON_BIN" -B -c '
import binascii, json, plistlib, sys

themes = []
blob = sys.stdin.buffer.read()
if blob:
    try:
        plist = plistlib.loads(blob)
        raw = plist.get("Workspace.customThemes")
        if isinstance(raw, (bytes, bytearray)):
            parsed = json.loads(raw.decode("utf-8"))
            if isinstance(parsed, list):
                themes = [t for t in parsed if isinstance(t, dict)]
    except Exception:
        themes = []

tokyo_night_storm = {
    "id": "tokyo-night-storm",
    "name": "Tokyo Night Storm",
    "appearance": "dark",
    "palette": {
        "background": "#24283b",
        "foreground": "#c0caf5",
        "cursor": "#c0caf5",
        "cursorText": "#1d202f",
        "selectionBackground": "#364a82",
        "selectionForeground": "#c0caf5",
        "ansi": [
            "#1d202f",
            "#f7768e",
            "#9ece6a",
            "#e0af68",
            "#7aa2f7",
            "#bb9af7",
            "#7dcfff",
            "#a9b1d6",
            "#4e5575",
            "#f7768e",
            "#9ece6a",
            "#e0af68",
            "#7aa2f7",
            "#bb9af7",
            "#7dcfff",
            "#c0caf5",
        ],
        "paletteGenerate": True,
        "paletteHarmonious": True,
        "paletteBase": {},
        "paletteOverrides": {},
    },
    "source": {"manual": {}},
    "createdAt": 787363200.0,
}

updated = [t for t in themes if t.get("id") != "tokyo-night-storm"]
updated.insert(0, tokyo_night_storm)
payload = json.dumps(updated, separators=(",", ":")).encode("utf-8")
print(binascii.hexlify(payload).decode("ascii"))
' )"

"$DEFAULTS_BIN" write "$DOMAIN" Workspace.customThemes -data "$theme_hex"

# 2. Theme & window chrome (solid Tokyo Night Storm, opaque, no blur)
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.appearance -string dark
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.darkThemeID -string tokyo-night-storm
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.darkUsesExtendedThemePalette -bool true
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalUseThemePalette -bool true
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.interfaceStyle -string useTheme
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.windowTransparencyPercent -float 0
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.windowBlurPercent -float 0
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalUsesDisplayP3 -bool true

# 3. Typography (matches Ghostty: JetBrains Mono 12 + font-thicken)
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalFontName -string "JetBrains Mono"
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalFontPointSize -float 12
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalFontSmoothing -bool true

# 4. Layout & padding (matches Ghostty: window-padding-x = 24, window-padding-y = 20)
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalPaddingX -float 24
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalPaddingY -float 20
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalPaddingColor -string background

# 5. Cursor & interaction (matches Ghostty: steady block, no-cursor override, copy-on-select, left Alt)
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalCursorStyle -string block
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalCursorStyleForced -bool true
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalCursorBlinkIntervalMilliseconds -int 0
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalCursorBlinkUsesCustomInterval -bool false
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalCopyOnSelect -bool true
"$DEFAULTS_BIN" write "$DOMAIN" Workspace.terminalOptionKeyBehavior -string leftActsAsAlt
