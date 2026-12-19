#!/usr/bin/env bash
# Revert macOS settings and debloat changes applied by macos/settings.sh and
# macos/debloat.sh back to Apple defaults, and re-enable Apple background agents.
# Safe to run repeatedly; uses tool seams for sandboxed testing.
set -uo pipefail

DEFAULTS_BIN="${DEFAULTS_BIN:-defaults}"
KILLALL_BIN="${KILLALL_BIN:-killall}"
SUDO_BIN="${SUDO_BIN:-sudo}"
PMSET_BIN="${PMSET_BIN:-pmset}"
SWIFT_BIN="${SWIFT_BIN:-swift}"
ACTIVATE_SETTINGS_BIN="${ACTIVATE_SETTINGS_BIN:-/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings}"
SOCKETFILTERFW_BIN="${SOCKETFILTERFW_BIN:-/usr/libexec/ApplicationFirewall/socketfilterfw}"

failed=0

d() {
  "$DEFAULTS_BIN" delete "$1" "$2" >/dev/null 2>&1 || true
}

dh() {
  "$DEFAULTS_BIN" -currentHost delete "$1" "$2" >/dev/null 2>&1 || true
}

_sudo_reset() {
  if [ "${DOTFILES_TUI_ASKPASS:-0}" = 1 ] && [ -n "${SUDO_ASKPASS:-}" ] && [ -x "${SUDO_ASKPASS:-}" ]; then
    "$SUDO_BIN" -A "$@"
  elif [ "${MACOS_SETTINGS_NO_SUDO_PROMPT:-0}" = 1 ] || [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    "$SUDO_BIN" -n "$@"
  else
    "$SUDO_BIN" "$@"
  fi
}

# ---- Appearance
d NSGlobalDomain AppleShowScrollBars
d NSGlobalDomain AppleReduceDesktopTinting
d NSGlobalDomain NSGlassTintAmount
d NSGlobalDomain NSTableViewDefaultSizeMode
d NSGlobalDomain AppleIconAppearanceCustomTintColor
d NSGlobalDomain AppleIconAppearanceTintColor
d NSGlobalDomain AppleAccentColor

# ---- Desktop & Dock
d com.apple.dock orientation
d com.apple.dock tilesize
d com.apple.dock magnification
d com.apple.dock autohide
d com.apple.dock autohide-delay
d com.apple.dock autohide-time-modifier
d com.apple.dock mineffect
d com.apple.dock minimize-to-application
d com.apple.dock show-process-indicators
d com.apple.dock show-recents
d com.apple.dock expose-group-apps
d com.apple.dock mru-spaces
d com.apple.dock persistent-apps
d com.apple.dock persistent-others
d com.apple.dock showDesktopGestureEnabled
d com.apple.dock showAppExposeGestureEnabled
for corner in tl tr bl br; do
  d com.apple.dock "wvous-$corner-corner"
  d com.apple.dock "wvous-$corner-modifier"
done
d NSGlobalDomain AppleWindowTabbingMode
d NSGlobalDomain NSCloseAlwaysConfirmsChanges

for key in \
  StandardHideDesktopIcons StandardHideWidgets StageManagerHideWidgets \
  HideDesktop EnableStandardClickToShowDesktop EnableDesktopClickToShowDesktop \
  GloballyEnabled EnableStageManagerDesktopIcons ShowRecentApps \
  EnableTiledWindowMargins AppWindowGroupingBehavior AutoHide; do
  d com.apple.WindowManager "$key"
done

# ---- Control Center & menu bar
for key in IsAnalog ShowAMPM ShowDate ShowDayOfWeek; do
  d com.apple.menuextra.clock "$key"
done
for key in BatteryShowPercentage BatteryShowEnergyMode FocusModes Timer Spotlight ShowSuggestions; do
  dh com.apple.controlcenter "$key"
done
dh com.apple.Spotlight MenuItemHidden
d com.apple.controlcenter RemoteLiveActivitiesEnabled
d com.apple.controlcenter ShowLiveActivitiesAtLockScreen

# ---- Spotlight & Siri
d com.apple.Spotlight EnabledPreferenceRules
d com.apple.assistant.support "Search Queries Data Sharing Status"

# ---- Finder
d NSGlobalDomain AppleShowAllExtensions
d NSGlobalDomain AppleDisableTagBasedIconTinting
d NSGlobalDomain NSNavPanelExpandedStateForSaveMode
d NSGlobalDomain NSNavPanelExpandedStateForSaveMode2
d NSGlobalDomain PMPrintingExpandedStateForPrint
d NSGlobalDomain PMPrintingExpandedStateForPrint2
for key in \
  NewWindowTarget FXPreferredViewStyle ShowPathbar ShowStatusBar \
  FXDefaultSearchScope _FXSortFoldersFirst _FXSortFoldersFirstOnDesktop \
  ShowHardDrivesOnDesktop ShowExternalHardDrivesOnDesktop ShowRemovableMediaOnDesktop \
  FXRemoveOldTrashItems WarnOnEmptyTrash NewWindowTargetPath \
  FXEnableExtensionChangeWarning QuitMenuItem ShowRecentTags FavoriteTagNames \
  "NSToolbar Configuration Browser"; do
  d com.apple.finder "$key"
done
d com.apple.desktopservices DSDontWriteNetworkStores
d com.apple.desktopservices DSDontWriteUSBStores

# ---- Screenshots
for key in target target-screenshot target-screenrecording location type disable-shadow; do
  d com.apple.screencapture "$key"
done

# ---- Keyboard & Symbolic HotKeys
d com.apple.symbolichotkeys AppleSymbolicHotKeys
for key in \
  KeyRepeat InitialKeyRepeat ApplePressAndHoldEnabled \
  NSAutomaticSpellingCorrectionEnabled WebAutomaticSpellingCorrectionEnabled \
  NSAutomaticCapitalizationEnabled NSAutomaticDashSubstitutionEnabled \
  NSAutomaticQuoteSubstitutionEnabled NSAutomaticPeriodSubstitutionEnabled; do
  d NSGlobalDomain "$key"
done
[ -x "$ACTIVATE_SETTINGS_BIN" ] && "$ACTIVATE_SETTINGS_BIN" -u >/dev/null 2>&1 || true

# ---- Trackpad
for dom in com.apple.AppleMultitouchTrackpad com.apple.driver.AppleBluetoothMultitouch.trackpad; do
  for key in Clicking Dragging DragLock TrackpadThreeFingerVertSwipeGesture; do
    d "$dom" "$key"
  done
done
d NSGlobalDomain com.apple.mouse.tapBehavior
dh NSGlobalDomain com.apple.mouse.tapBehavior
d NSGlobalDomain com.apple.swipescrolldirection

# ---- Accessibility
for key in cursorIsCustomized cursorFill cursorOutline systemTranscriptionTranscriptionViewFont; do
  d com.apple.universalaccess "$key"
done

# ---- Rex.app appearance defaults (com.superlogical.rex)
for key in \
  Workspace.customThemes Workspace.appearance Workspace.darkThemeID Workspace.lightThemeID \
  Workspace.darkUsesExtendedThemePalette Workspace.lightUsesExtendedThemePalette Workspace.terminalUseThemePalette \
  Workspace.interfaceStyle Workspace.windowTransparencyPercent Workspace.windowBlurPercent \
  Workspace.terminalUsesDisplayP3 Workspace.terminalFontName Workspace.terminalFontPointSize \
  Workspace.terminalFontSmoothing Workspace.terminalPaddingX Workspace.terminalPaddingY \
  Workspace.terminalPaddingColor Workspace.terminalCursorStyle Workspace.terminalCursorStyleForced \
  Workspace.terminalCursorBlinkIntervalMilliseconds Workspace.terminalCursorBlinkUsesCustomInterval \
  Workspace.terminalCopyOnSelect Workspace.terminalOptionKeyBehavior; do
  d com.superlogical.rex "$key"
done

# ---- Default terminal (restore Apple Terminal.app via LaunchServices)
if [ -f "$(dirname "$0")/default-terminal.swift" ]; then
  if command -v "$SWIFT_BIN" >/dev/null 2>&1 || [ -x "$SWIFT_BIN" ]; then
    "$SWIFT_BIN" "$(dirname "$0")/default-terminal.swift" --reset >/dev/null 2>&1 || true
  fi
fi

# ---- Debloat preferences
d com.apple.assistant.support "Assistant Enabled"
d com.apple.Siri StatusMenuVisible
d com.apple.Siri VoiceTriggerUserEnabled
d com.apple.lookup.shared LookupSuggestionsDisabled
d com.apple.AdLib allowApplePersonalizedAdvertising
d com.apple.AdLib allowIdentifierForAdvertising
d com.apple.gamed Disabled

# ---- System-level settings (only when sudo works without hanging)
if [ "${MACOS_RESET_SKIP_SYSTEM:-0}" != 1 ]; then
  if command -v "$PMSET_BIN" >/dev/null 2>&1; then
    _sudo_reset "$PMSET_BIN" restoredefaults >/dev/null 2>&1 || true
  fi
  _sudo_reset "$DEFAULTS_BIN" delete /Library/Preferences/.GlobalPreferences com.apple.mouse.tapBehavior >/dev/null 2>&1 || true
  if [ -x "$SOCKETFILTERFW_BIN" ]; then
    _sudo_reset "$SOCKETFILTERFW_BIN" --setstealthmode off >/dev/null 2>&1 || true
  fi
fi

# ---- Re-enable Apple background agents
if [ -f "$(dirname "$0")/agents.sh" ]; then
  bash "$(dirname "$0")/agents.sh" enable || failed=1
fi

# ---- Restart affected macOS UI services
if [ "${MACOS_RESET_SKIP_RESTART:-0}" != 1 ]; then
  "$KILLALL_BIN" Dock Finder ControlCenter SystemUIServer cfprefsd >/dev/null 2>&1 || true
fi

exit "$failed"
