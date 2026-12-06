#!/usr/bin/env bash
# macOS settings: the ones that differ from a fresh Mac, in System Settings
# (Appearance, Desktop & Dock, Control Center, Spotlight, Battery, Displays,
# Accessibility, Keyboard, Trackpad), Finder and screenshots. Run by install.sh; safe to
# run on its own and again. Some take effect only after logging out.

set -uo pipefail
failed=0
w() {
  defaults write "$@" 2>/dev/null || {
    printf '    ! could not set %s %s\n' "$1" "$2" >&2
    failed=1
    return 1
  }
}
wh() { defaults -currentHost write "$@" 2>/dev/null || { printf '    ! could not set %s %s (this Mac)\n' "$1" "$2" >&2; failed=1; }; }
_sudo() {
  if [ "${DOTFILES_TUI_ASKPASS:-0}" = 1 ] && [ -n "${SUDO_ASKPASS:-}" ] && [ -x "${SUDO_ASKPASS:-}" ]; then
    sudo -A "$@"
  elif [ "${MACOS_SETTINGS_NO_SUDO_PROMPT:-0}" = 1 ] || [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    sudo -n "$@"
  else
    sudo "$@"
  fi
}

# ---- Appearance (light or dark, the accent, folder and highlight colours and the
# wallpaper come from `theme`)
w NSGlobalDomain AppleShowScrollBars -string WhenScrolling              # scroll bars: when scrolling
w NSGlobalDomain AppleReduceDesktopTinting -bool true                   # wallpaper tinting in windows: off
w NSGlobalDomain NSGlassTintAmount -int 1                               # Liquid Glass: tinted
w NSGlobalDomain NSTableViewDefaultSizeMode -int 1                      # sidebar icon size: small

# ---- Language & Region
w NSGlobalDomain AppleLanguages -array en-US pt-PT
w NSGlobalDomain AppleLocale -string 'en_US@rg=ptzzzz'                   # English (US), region Portugal

# ---- Desktop & Dock
w com.apple.dock orientation -string right
w com.apple.dock tilesize -int 34
w com.apple.dock magnification -bool false
w com.apple.dock autohide -bool true
w com.apple.dock autohide-delay -float 0                                # show it straight away
w com.apple.dock autohide-time-modifier -float 0.3                      # quick slide
w com.apple.dock mineffect -string scale
w com.apple.dock minimize-to-application -bool true
w com.apple.dock show-process-indicators -bool true                     # dots under open apps
w com.apple.dock show-recents -bool false                               # no suggested or recent apps
w com.apple.dock expose-group-apps -bool true                           # Mission Control: group windows by app
w com.apple.dock mru-spaces -bool true                                  # rearrange Spaces by most recent use
for corner in tl tr bl br; do                                           # hot corners: none
  w com.apple.dock "wvous-$corner-corner" -int 1
  w com.apple.dock "wvous-$corner-modifier" -int 0
done
w NSGlobalDomain AppleWindowTabbingMode -string manual                  # prefer tabs: never
w NSGlobalDomain NSCloseAlwaysConfirmsChanges -bool true                # ask to keep changes when closing
w com.apple.WindowManager StandardHideDesktopIcons -bool true           # show items on desktop: off
w com.apple.WindowManager StandardHideWidgets -bool true                # show widgets on desktop: off
w com.apple.WindowManager StageManagerHideWidgets -bool true
w com.apple.WindowManager HideDesktop -bool true
w com.apple.WindowManager EnableStandardClickToShowDesktop -bool false  # click wallpaper to show desktop: off
w com.apple.WindowManager EnableDesktopClickToShowDesktop -bool false
w com.apple.WindowManager GloballyEnabled -bool false                   # Stage Manager: off
w com.apple.WindowManager EnableStageManagerDesktopIcons -bool false
w com.apple.WindowManager ShowRecentApps -bool false
w com.apple.WindowManager EnableTiledWindowMargins -bool false          # tiled windows have margins: off
w com.apple.WindowManager AppWindowGroupingBehavior -int 0              # Stage Manager: one window at a time
w com.apple.WindowManager AutoHide -bool true                           # Stage Manager: hide recent apps

# Seed the Dock with the apps that are installed, and nothing on the right of
# the separator (no Downloads). Done once per Mac, so later changes to the Dock stay.
tile() {
  printf '<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file://%s/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>' "${1// /%20}"
}
state="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
if [ ! -f "$state/dock-apps-set" ]; then
  tiles=()
  for app in "/Applications/Ghostty.app" \
    "/Applications/Antigravity.app" "/Applications/Google Chrome.app" \
    "/System/Applications/System Settings.app"; do
    [ -d "$app" ] && tiles+=("$(tile "$app")")
  done
  if { [ "${#tiles[@]}" -eq 0 ] || w com.apple.dock persistent-apps -array "${tiles[@]}"; } &&
    w com.apple.dock persistent-others -array; then
    mkdir -p "$state" && date +%F > "$state/dock-apps-set" || failed=1
  fi
fi

# ---- Control Center and menu bar
w com.apple.menuextra.clock IsAnalog -bool false                        # digital clock
w com.apple.menuextra.clock ShowAMPM -bool true
w com.apple.menuextra.clock ShowDate -int 0                              # date: when space allows
w com.apple.menuextra.clock ShowDayOfWeek -bool true
wh com.apple.controlcenter BatteryShowPercentage -bool true             # battery: show percentage
wh com.apple.controlcenter BatteryShowEnergyMode -int 0                 # battery: don't show Energy Mode
wh com.apple.controlcenter FocusModes -int 8                            # Focus: show in menu bar when active
wh com.apple.controlcenter Timer -int 8                                 # timer: don't show in menu bar
wh com.apple.controlcenter Spotlight -int 8                             # Spotlight: don't show in menu bar
wh com.apple.Spotlight MenuItemHidden -bool true
wh com.apple.controlcenter ShowSuggestions -bool true
w com.apple.controlcenter RemoteLiveActivitiesEnabled -bool true        # iPhone Live Activities: on
w com.apple.controlcenter ShowLiveActivitiesAtLockScreen -bool false    # ... but not on the lock screen
defaults delete com.apple.campo "NSStatusItem VisibleCC Item-0" 2>/dev/null || true   # Siri AI: not in menu bar

# ---- Spotlight and Siri
# Search results: apps, files, folders, menu items, related content (plus OneDrive when active).
profile_file="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/profile"
if [ -z "${CLOUD_PROVIDER:-}" ] && [ -f "$profile_file" ]; then
  CLOUD_PROVIDER="$(awk -F= '/^CLOUD_PROVIDER=/{v=$2; gsub(/^["'\'']|["'\'']$/, "", v); print v; exit}' "$profile_file" 2>/dev/null || true)"
fi
spotlight_rules=(Custom.relatedContents System.files System.folders System.iphoneApps System.menuItems)
if [ "${CLOUD_PROVIDER:-}" = "onedrive" ]; then
  spotlight_rules=(Custom.relatedContents "FileProvider.com.microsoft.OneDrive.FileProvider/OneDrive" System.files System.folders System.iphoneApps System.menuItems)
fi
w com.apple.Spotlight EnabledPreferenceRules -array "${spotlight_rules[@]}"
w com.apple.assistant.support "Search Queries Data Sharing Status" -int 2   # help Apple improve Search: off

# ---- Finder
w NSGlobalDomain AppleShowAllExtensions -bool true                      # show all filename extensions
w NSGlobalDomain AppleDisableTagBasedIconTinting -bool true             # don't tint folders with tag colours
w com.apple.finder NewWindowTarget -string PfHm                         # new windows: home folder
w com.apple.finder FXPreferredViewStyle -string Nlsv                    # preferred view: List
w com.apple.finder ShowPathbar -bool true
w com.apple.finder ShowStatusBar -bool true
w com.apple.finder FXDefaultSearchScope -string SCcf                    # search the current folder
w com.apple.finder _FXSortFoldersFirst -bool true                       # folders on top: in windows
w com.apple.finder _FXSortFoldersFirstOnDesktop -bool true              # ... and on the desktop
w com.apple.finder ShowHardDrivesOnDesktop -bool false
w com.apple.finder ShowExternalHardDrivesOnDesktop -bool false
w com.apple.finder ShowRemovableMediaOnDesktop -bool false
w com.apple.finder FXRemoveOldTrashItems -bool true                     # empty Trash items after 30 days
w com.apple.finder WarnOnEmptyTrash -bool false
w com.apple.finder NewWindowTargetPath -string "file://$HOME/"
w com.apple.finder FXEnableExtensionChangeWarning -bool false           # no warning when changing an extension
w com.apple.finder QuitMenuItem -bool true                              # ⌘Q quits Finder
w com.apple.finder ShowRecentTags -bool false                           # no Tags in the sidebar
w com.apple.finder FavoriteTagNames -array ""                           # ... nor in menus
w com.apple.desktopservices DSDontWriteNetworkStores -bool true         # no .DS_Store on network drives
w com.apple.desktopservices DSDontWriteUSBStores -bool true             # ... nor on USB drives
w NSGlobalDomain NSNavPanelExpandedStateForSaveMode -bool true          # Save dialogs open expanded
w NSGlobalDomain NSNavPanelExpandedStateForSaveMode2 -bool true
w NSGlobalDomain PMPrintingExpandedStateForPrint -bool true             # Print dialogs open expanded
w NSGlobalDomain PMPrintingExpandedStateForPrint2 -bool true
# Sidebar favourites: Applications, then the home folder, then Developer.
mkdir -p "$HOME/Developer"
swift "$(dirname "$0")/sidebar.swift" /Applications "$HOME" "$HOME/Developer" 2>/dev/null \
  || printf '    i skipped Finder sidebar ordering (deprecated macOS API unavailable or /Applications not in Favorites)\n'
# Toolbar: Back, View, Share, Action, Search (no Group or Tags).
w com.apple.finder "NSToolbar Configuration Browser" '<dict>
  <key>TB Display Mode</key><integer>2</integer>
  <key>TB Icon Size Mode</key><integer>1</integer>
  <key>TB Is Shown</key><true/>
  <key>TB Size Mode</key><integer>1</integer>
  <key>TB Item Identifiers</key><array>
    <string>com.apple.finder.BACK</string><string>com.apple.finder.SWCH</string>
    <string>NSToolbarSpaceItem</string><string>com.apple.finder.SHAR</string>
    <string>com.apple.finder.ACTN</string><string>NSToolbarSpaceItem</string>
    <string>com.apple.finder.SRCH</string>
  </array>
</dict>'

# ---- Screenshots: to the clipboard; recordings (and the "save to file"
# shortcuts) go to ~/Pictures/Screenshots, as PNG without the window shadow.
mkdir -p "$HOME/Pictures/Screenshots"
w com.apple.screencapture target -string clipboard
w com.apple.screencapture target-screenshot -string clipboard
w com.apple.screencapture target-screenrecording -string file
w com.apple.screencapture location -string "$HOME/Pictures/Screenshots"
w com.apple.screencapture type -string png
w com.apple.screencapture disable-shadow -bool true

# ---- Keyboard shortcuts (System Settings › Keyboard › Keyboard Shortcuts)
# hotkey ID on|off CHAR KEYCODE MODIFIERS; modifiers: ⇧ 131072, ⌃ 262144,
# ⌥ 524288, ⌘ 1048576 (added together).
hotkey() {
  w com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "$1" \
    "<dict><key>enabled</key><$2/><key>value</key><dict><key>parameters</key><array><integer>$3</integer><integer>$4</integer><integer>$5</integer></array><key>type</key><string>standard</string></dict></dict>"
}
hotkey_off() { w com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "$1" "<dict><key>enabled</key><false/></dict>"; }
hotkey 28  true 54  22 1966080  # Screenshots: save the whole screen as a file, ⌃⌥⇧⌘6
hotkey 29  true 55  26 1966080  # Screenshots: copy the whole screen to the clipboard, ⌃⌥⇧⌘7
hotkey 30  true 56  28 1966080  # Screenshots: save a selected area as a file, ⌃⌥⇧⌘8
hotkey 31  true 57  25 1966080  # Screenshots: copy a selected area to the clipboard, ⌃⌥⇧⌘9
hotkey 184 true 48  29 1966080  # Screenshots: the options toolbar, ⌃⌥⇧⌘0
# Keyboard Shortcuts > Mission Control.
hotkey 79  true  65535 33 1966080   # Move left a space: ⌃⌥⇧⌘º
hotkey 80  false 65535 123 8781824  # Alternate left shortcut: off
hotkey 81  true  65535 30 1966080   # Move right a space: ⌃⌥⇧⌘´
hotkey 82  false 65535 124 8781824  # Alternate right shortcut: off
hotkey 118 false 49 18 1966080      # Switch to Desktop 1: off
hotkey 119 false 50 19 1966080      # Switch to Desktop 2: off
hotkey 120 false 51 20 1966080      # Switch to Desktop 3: off
hotkey 121 false 52 21 1966080      # Switch to Desktop 4: off
hotkey 122 false 53 23 1966080      # Switch to Desktop 5: off
# Keyboard Shortcuts > Windows (IDs from KeyboardSettings' DefaultShortcutsTable).
hotkey 237 true 13  36 1966080  # Fill: ⌃⌥⇧⌘Return
hotkey 240 true 104 4  1966080  # Left half: ⌃⌥⇧⌘H
hotkey 241 true 108 37 1966080  # Right half: ⌃⌥⇧⌘L
hotkey 242 true 107 40 1966080  # Top half: ⌃⌥⇧⌘K
hotkey 243 true 106 38 1966080  # Bottom half: ⌃⌥⇧⌘J
hotkey 244 true 117 32 1966080  # Top-left quarter: ⌃⌥⇧⌘U
hotkey 245 true 105 34 1966080  # Top-right quarter: ⌃⌥⇧⌘I
hotkey 246 true 110 45 1966080  # Bottom-left quarter: ⌃⌥⇧⌘N
hotkey 247 true 109 46 1966080  # Bottom-right quarter: ⌃⌥⇧⌘M
hotkey_off 36                   # Show Desktop (F11): off
hotkey_off 37                   # Show Desktop, its other key: off
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true

# ---- Battery & Power (asks for your password only when a value differs).
pmset_val() {
  pmset -g custom 2>/dev/null | awk -v sec="$1" -v key="$2" '
    $0 ~ "^"sec":" { in_sec=1; next }
    /^[A-Za-z].*:$/ { in_sec=0 }
    in_sec && $1 == key { print $2; exit }
  '
}
_pmset_ensure() {
  local section="$1" flag="$2" key="$3" want="$4" desc="$5" cur
  cur="$(pmset_val "$section" "$key")"
  if [ -n "$cur" ] && [ "$cur" != "$want" ]; then
    _sudo pmset "$flag" "$key" "$want" || { printf '    ! could not set %s\n' "$desc" >&2; failed=1; }
  fi
}
_pmset_ensure "Battery Power" -b displaysleep 10 "the battery display sleep"
_pmset_ensure "Battery Power" -b powernap     0  "Power Nap off on battery"
_pmset_ensure "Battery Power" -b lowpowermode 1  "Low Power Mode on battery"
_pmset_ensure "AC Power"      -c womp         0  "Wake for Network Access off on AC"

# ---- Firewall: Application Firewall + stealth mode (asks for your password when off).
fw="/usr/libexec/ApplicationFirewall/socketfilterfw"
if [ -x "$fw" ]; then
  if ! "$fw" --getglobalstate 2>/dev/null | grep -q 'State = [12]'; then
    _sudo "$fw" --setglobalstate on >/dev/null \
      || { printf '    ! could not enable the macOS firewall\n' >&2; failed=1; }
  fi
  if ! "$fw" --getstealthmode 2>/dev/null | grep -qiE 'stealth mode is on|stealth mode enabled'; then
    _sudo "$fw" --setstealthmode on >/dev/null \
      || { printf '    ! could not enable firewall stealth mode\n' >&2; failed=1; }
  fi
fi

# ---- Displays: built-in display at "More Space" (1920 × 1243), via displayplacer.
if command -v displayplacer >/dev/null; then
  builtin_id="$(displayplacer list | awk '/^Persistent screen id:/{id=$4} /^Type:.*built in/{print id; exit}')"
  if [ -n "$builtin_id" ]; then
    displayplacer "id:$builtin_id res:1920x1243 scaling:on" >/dev/null 2>&1 \
      || { printf '    ! could not set the built-in display to 1920 x 1243\n' >&2; failed=1; }
  fi
else
  printf '    ! skipped the display resolution: displayplacer is not installed (brew install displayplacer)\n' >&2
  failed=1
fi

# ---- Keyboard: fast key repeat, and no automatic text changes
w NSGlobalDomain KeyRepeat -int 2
w NSGlobalDomain InitialKeyRepeat -int 15                               # short delay before repeating
w NSGlobalDomain ApplePressAndHoldEnabled -bool false                   # hold a key to repeat it, not for accents
w NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false       # no autocorrect
w NSGlobalDomain WebAutomaticSpellingCorrectionEnabled -bool false
w NSGlobalDomain NSAutomaticCapitalizationEnabled -bool false           # no automatic capitals
w NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false         # no smart dashes
w NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false        # no smart quotes
w NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled -bool false       # no period on double space

# ---- Trackpad (built-in and Magic Trackpad)
for d in com.apple.AppleMultitouchTrackpad com.apple.driver.AppleBluetoothMultitouch.trackpad; do
  w "$d" Clicking -bool true                                            # tap to click
  w "$d" Dragging -bool true                                            # tap-drag, without drag lock
  w "$d" DragLock -bool false
  w "$d" TrackpadThreeFingerVertSwipeGesture -int 2                     # three fingers down: App Exposé
done
w NSGlobalDomain com.apple.mouse.tapBehavior -int 1
defaults -currentHost write NSGlobalDomain com.apple.mouse.tapBehavior -int 2 || true
# Tap to click on the login screen too (asks for your password, once).
if [ "$(defaults read /Library/Preferences/.GlobalPreferences com.apple.mouse.tapBehavior 2>/dev/null)" != 1 ]; then
  _sudo defaults write /Library/Preferences/.GlobalPreferences com.apple.mouse.tapBehavior -int 1 \
    || { printf '    ! could not set tap to click on the login screen\n' >&2; failed=1; }
fi
w NSGlobalDomain com.apple.swipescrolldirection -bool false             # natural scrolling: off
w com.apple.dock showDesktopGestureEnabled -bool false                  # spread thumb and fingers: off
w com.apple.dock showAppExposeGestureEnabled -bool true                 # App Exposé: swipe down

# ---- Accessibility
# macOS lets only apps with Full Disk Access write this domain, so check once
# and say how to fix it rather than failing on every key.
ua=com.apple.universalaccess
if defaults write $ua dotfilesWriteProbe -bool true 2>/dev/null; then
  defaults delete $ua dotfilesWriteProbe 2>/dev/null
  w $ua cursorIsCustomized -bool true
  w $ua cursorFill -dict red -float 0.654902 green -float 0.752941 blue -float 0.501961 alpha -float 1   # Everforest green #A7C080
  w $ua cursorOutline -dict red -float 0 green -float 0 blue -float 0 alpha -float 1
  w $ua systemTranscriptionTranscriptionViewFont -dict fontName -string "JetBrains Mono" fontSize -int 32  # Live Captions
else
  failed=1
  printf '    ! skipped Accessibility (pointer colour, Live Captions font): this terminal needs Full Disk Access.\n' >&2
  printf '      Turn it on in System Settings > Privacy & Security > Full Disk Access, quit and reopen\n' >&2
  printf '      the terminal, then run: %s\n' "$0" >&2
  if [ -z "${DOTFILES_NONINTERACTIVE:-}" ]; then
    open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles" 2>/dev/null || true
  fi
fi

# Restart what reads these.
killall Dock Finder ControlCenter SystemUIServer cfprefsd 2>/dev/null || true

exit "$failed"
