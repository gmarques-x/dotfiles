# dotfiles

A pure macOS OS, desktop, shell, terminal, and apps foundation with **Home Setup** (Google Drive Mirror) and **Pro Setup** (OneDrive + dual GitHub `includeIf` isolation) profiles, one unified 24-theme switcher, and drop-in auto-bonding seams (`~/.config/dotfiles/{profile,theme.d,doctor.d}`) for sibling repos (`second-brain`, `agent-skills`, `lab-vpn`).

Explore the interactive [3D Architecture Atlas](https://gmarques-x.github.io/dotfiles/) for a visual overview of the stack.

## Install

On a fresh Mac, open Terminal and run:

```sh
curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
```

It installs Apple's Command Line Tools first (click **Install** in the window that opens; the script waits), clones this repo to `~/Developer/dotfiles`, and launches a full-screen Zen-mode installer TUI (`bin/install-tui.py`) showing centered steps, live sub-tasks, and an animated progress bar. Press `l` at any time to open the live log viewer, or pass `--plain` (`DOTFILES_PLAIN=1`) for classic line-by-line output. Preview the TUI safely without modifying your Mac with `./install.sh --demo`. On a Mac that already has the repo, run `~/Developer/dotfiles/install.sh`.

You can clone the public repository without signing in. The installer asks you to sign in with `gh` during Git and GitHub setup.

The installer runs these steps in order, and is safe to run again; finished steps are skipped:

0. **Profile (`Home Setup` vs `Pro Setup`)**: selects personal MacBook (**Home** + Google Drive Mirror) or work MacBook Pro (**Pro** + pre-installed OneDrive + dual GitHub isolation) — or honors `DOTFILES_PROFILE=home|pro` — and writes `~/.config/dotfiles/profile` (`PROFILE`, `CLOUD_PROVIDER`, `CLOUD_ROOT`).
1. **Command Line Tools and Homebrew**: installs each if missing (Homebrew asks for your Mac password).
2. **Cloud Storage**:
   - **Home Setup**: installs `google-drive` cask, sets `com.google.drivefs.settings` (`AutoStartOnLogin=true`, `PromptToBackupDevices=false`), launches Google Drive, presents a highlighted manual step to enable **Mirror files**, and auto-verifies a real local APFS `~/My Drive` folder (rejecting unmirrored Stream-only stubs).
   - **Pro Setup**: skips installing Google Drive and OneDrive; auto-detects existing `~/Library/CloudStorage/OneDrive*` (prompting if multiple exist).
3. **Apps and command-line tools**:
   - All apps in [`Brewfile.apps`](Brewfile.apps) and fonts/CLI tools in [`Brewfile`](Brewfile) are grouped by category in the interactive checklist picker. `obsidian` and `lab-vpn` live in their own standalone repos; `onedrive` is available as an optional cask in `Brewfile.apps`.
   - **Space** marks or unmarks an item, **a** toggles all, **/** filters, and **Return** installs the marked ones. On first run, `claude`, `claude-code`, `chatgpt`, `codex`, and `onedrive` start unmarked (and on **Pro**, `google-chrome`, `mailspring`, and `microsoft-teams` also start unmarked while `google-drive` is excluded). Your selection is saved in `~/.local/state/dotfiles/packages` and reused by `dots-sync`.
   - Rosetta is installed first when Steam is chosen (Steam is an Intel app), Chrome is made the default browser when chosen (with `defaultbrowser`), Mailspring is made the default mail client when chosen, and when Blender is chosen, `uv` is installed, the `blender` MCP server (`mcp-for-blender`) is registered in `~/.gemini/config/mcp_config.json`, and the `MCP for Blender` addon is installed and enabled automatically.
   - An app that's already in `/Applications` outside Homebrew is left alone.
4. **Folders, configs, and LAN network-share**: creates `~/Developer`, `~/.hushlogin`, XDG folders, and `~/.config/dotfiles/{theme.d,doctor.d}` bonding directories; links configs into `~/.config` (creating a real `~/.config/git/` directory so `local` and `allowed_signers` stay outside the repo); cleans legacy `~/` dotfiles; imports zsh history into atuin; installs yazi plugins and Neovim LazyVim plugins; and optionally prompts for a LAN SMB share IP (saved only locally in `~/.local/state/dotfiles/network-share-host`, never hardcoded in Git), mounting `smb://guest:@<IP>/network-share` → `/Volumes/network-share` and linking `~/network-share` (or recording a manual reminder if unreachable).
5. **`~/.ssh` in Cloud Storage**: links `~/.ssh` to `$CLOUD_ROOT/dot-ssh` on both Home (Google Drive Mirror) and Pro (OneDrive), copying any local-only files across first, and enforces `chmod 700 ~/.ssh/` and `chmod 600 ~/.ssh/id_*`.
6. **Git and GitHub**: writes machine-local `~/.config/git/local` and `~/.config/git/allowed_signers` directly in `~/.config/git/`. On **Home**, configures your personal identity and `gh` CLI globally. On **Pro**, configures your **Work** identity and `gh` CLI globally, plus `~/.config/git/personal`, `~/.ssh/config.d/github-personal.conf` (`Host github-personal`), and strict `includeIf` blocks scoped **only** to `~/Developer/dotfiles/`, `~/Developer/agent-skills/`, and `~/Developer/lab-vpn/` (excluding `second-brain`).

7. **macOS settings**: [`macos/settings.sh`](macos/settings.sh) applies these preferences:
   - **Appearance**: scroll bars only while scrolling, no wallpaper tinting, tinted Liquid Glass. Light or dark, the accent and folder colours, and the wallpaper come from the theme (step 10). Text highlights are always yellow.
   - **Language & Region**: English (US) first, Portuguese (Portugal) second, with Portugal as the region
   - **Dock**: on the right, size 34, no magnification, hides automatically with no delay and a quick slide, Scale effect, minimise into the app icon, dots under open apps, no suggested or recent apps. On the first run it pins Ghostty, Antigravity, Chrome and System Settings (those installed) and leaves nothing on the right of the separator (no Downloads).
   - **Desktop and windows**: no icons or widgets on the desktop; nothing shows the desktop (clicking the wallpaper, the F11 shortcuts, the spread-fingers gesture and hot corners are all off); Stage Manager off; Mission Control groups windows by app and rearranges Spaces by recent use; documents use tabs only when requested, and closing asks whether to keep changes.
   - **Keyboard**: fast key repeat with a short delay, held keys repeat (no accent popup), no autocorrect, automatic capitals, smart dashes, smart quotes or double-space period
   - **Keyboard shortcuts**: with Hyperkey (Caps Lock → ⌃⌥⇧⌘), ⌃⌥⇧⌘H tiles the active window left, ⌃⌥⇧⌘J bottom, ⌃⌥⇧⌘K top, and ⌃⌥⇧⌘L right. ⌃⌥⇧⌘U and ⌃⌥⇧⌘I tile to the top-left and top-right quarters. ⌃⌥⇧⌘N and ⌃⌥⇧⌘M tile to the bottom-left and bottom-right quarters. ⌃⌥⇧⌘Return fills the desktop. ⌃⌥⇧⌘6 saves the whole screen, ⌃⌥⇧⌘7 copies it to the clipboard, ⌃⌥⇧⌘8 saves a selected area, ⌃⌥⇧⌘9 copies it to the clipboard, and ⌃⌥⇧⌘0 opens the screenshot options. (⌘S stays Save.)
   - **Accessibility**: Everforest green pointer (`#A7C080`), Live Captions in JetBrains Mono 32
   - **Trackpad**: tap to click (also on the login screen), tap-drag, natural scrolling off, three fingers down for App Exposé
   - **Control Center and menu bar**: digital clock with the day of the week and AM/PM, the date when space allows; Focus shown when on; battery percentage; Energy Mode, Timer, Spotlight and Siri AI hidden. iPhone Live Activities are enabled and hidden on the lock screen.
   - **Spotlight and Siri**: results from apps, files, folders, menu items, related content (plus OneDrive FileProvider only when `CLOUD_PROVIDER=onedrive`); "Help Apple improve Search" off
   - **Finder**: List view with the path and status bars, all filename extensions, folders on top (windows and desktop), no disks on the desktop, new windows open your home folder, search the current folder, no warning when changing an extension, ⌘Q quits Finder, Trash emptied after 30 days without a warning, no tags in the sidebar or tag tint on folders, small sidebar icons, toolbar without the Group and Tags buttons. The sidebar's Favourites start with Applications, then your home folder, then Developer ([`macos/sidebar.swift`](macos/sidebar.swift)).
   - **Files**: no `.DS_Store` files on network or USB drives; Save and Print dialogs open expanded
   - **Screen capture**: screenshots go to the clipboard; screen recordings save to `~/Pictures/Screenshots`, as PNG without the window shadow
   - **Battery**: display turns off after 10 minutes on battery (asks for your password when it changes it)
   - **Displays**: built-in display at "More Space", 1920 × 1243 (with `displayplacer` from the Brewfile)

   Run it on its own with `macos/settings.sh`. Some settings need a log out. If the Accessibility ones report an error, give your terminal Full Disk Access and run it again.

   In System Settings, choose **Portuguese** under **Keyboard → Text Input → Edit**.

8. **Siri, suggestions and ads off**: [`macos/debloat.sh`](macos/debloat.sh) turns off Siri ("Hey Siri" and its menu item too), Look Up suggestions, personalised ads and Game Center, then [`macos/agents.sh`](macos/agents.sh) stops about 15 Apple background agents for them (Siri, suggestions, ads, News, Tips; for your user only, no sudo, SIP stays on). They stop at your next login. `macos/agents.sh status` shows them, `macos/agents.sh enable` turns them back on.
9. **Remove Apple apps**: lists whichever of GarageBand, iMovie, Keynote, Numbers and Pages are installed, plus GarageBand's sound library (several GB, kept if Logic Pro is installed), and after you confirm moves them to the Trash. They can be reinstalled from the App Store. The other built-in apps (Safari, Mail, Music, Photos, News, Stocks, ...) are on the read-only system volume, so macOS doesn't let them be removed.
10. **Theme & Shell**: on interactive runs, opens the Zen-mode Theme & Wallpaper picker (`bin/theme-tui.py`) so you can preview and apply a theme and wallpaper before finishing (press `Esc`/`q` to keep your current choice or fall back to Everforest Dark Medium on a fresh Mac; non-interactive runs apply automatically). Sets `zsh` as your default shell if needed, and finishes with a **reboot recommendation** so all macOS settings, shortcuts, and background agents take full effect. See [Themes](#themes).

Options, flags and environment variables:

| Option | Effect |
| --- | --- |
| `--demo` | Preview the Zen-mode animated TUI without modifying the system |
| `--plain` / `DOTFILES_PLAIN=1` | Use classic line-by-line output instead of the Zen TUI |
| `DOTFILES_PROFILE=home\|pro` | Select Home Setup (Google Drive Mirror) or Pro Setup (OneDrive + dual GitHub) without prompting |
| `CLOUD_SSH_DIR=name` | Use a different folder in Cloud Storage instead of `dot-ssh` |
| `NETWORK_SHARE_HOST`, `NETWORK_SHARE_NAME` | Override LAN SMB share target (prompted interactively; saved in `~/.local/state/dotfiles/network-share-host`) |
| `DOTFILES_SKIP="profile cloud brew configs network-share ssh github macos debloat trash theme"` | Skip any of those steps (`trash` is removing the Apple apps) |

## What goes where

| In this repo | Linked as |
| --- | --- |
| `zsh/.zshenv` | `~/.zshenv` (sets `ZDOTDIR=~/.config/zsh` and the XDG folders) |
| `zsh/`, `ghostty/`, `starship/` | `~/.config/zsh`, `~/.config/ghostty`, `~/.config/starship` |
| `git/{config,ignore,theme}` | `~/.config/git/{config,ignore,theme}` (real `~/.config/git/` dir keeps `local`, `personal`, and `allowed_signers` outside the repo) |
| `eza/`, `bat/`, `yazi/`, `fastfetch/`, `htop/`, `glow/`, `lazygit/`, `atuin/`, `wget/`, `trippy/` | the same names in `~/.config` |
| `nvim/` | `~/.config/nvim` (LazyVim) |
| `vim/` | `~/.config/vim` (Vim 9.1 reads `~/.config/vim/vimrc`, so there's no `~/.vimrc`) |
| `vscode/settings.json` | `~/Library/Application Support/Code/User/settings.json` and `~/.config/vscode/settings.json` |
| `bin/theme`, `bin/dots-sync`, `bin/dots-doctor`, `bin/agy-statusline.py` | `~/.local/bin/theme`, `~/.local/bin/dots-sync`, `~/.local/bin/dots-doctor`, `~/.local/bin/agy-statusline` |
| `ssh/config` | copied to `~/.ssh/config` only if there isn't one |
| `rectangle/` | `~/.config/rectangle` (a link, and the source of the import below) |
| `hyperkey/` | `~/.config/hyperkey` (a link, and the source of the import below) |
| `thor/` (seed only) | its `apps.json` is copied once into `~/.config/thor`, a local folder that is not in Git |

**App settings.** The installer uses `XDG_CONFIG_HOME` (usually `~/.config`) for settings when an app supports it or a link can redirect just the configuration. App profiles, databases, caches, and macOS containers stay in their native locations.

- **Thor** keeps the live bindings in `~/.config/thor/apps.json`. The installer links Thor's Application Support folder to that directory and retains the old copy in its backup folder. Close Thor before migrating. If the move is blocked, the copy fallback writes only with Thor closed, no container and a native folder that is absent or real, and never through a link. Nothing is changed when Thor's folder or its `apps.json` resolves into this checkout, or when `~/.config/thor/apps.json` is a link. If Thor's folder changes while it moves, it goes back and both copies stay. The menu bar preference still uses macOS defaults, and `~/.config/thor/defaults.plist` exposes its saved snapshot.
- **Rectangle** imports the saved shortcuts and preferences on first setup and uses macOS preferences while running. Rectangle may ask for Accessibility and login-item approval.
- **Hyperkey** imports the saved preferences on first setup (remapping Caps Lock to ⌃⌥⇧⌘ and launching on login) when `com.knollsoft.Hyperkey` has no existing settings. Hyperkey asks for Accessibility permission on first launch.
- **Auto-Bonding Seams** live at `~/.config/dotfiles/profile`, `~/.config/dotfiles/theme.d/`, and `~/.config/dotfiles/doctor.d/`. Sibling repos (`second-brain`, `agent-skills`, `lab-vpn`) read `profile` and drop executable hooks into `theme.d/` and `doctor.d/` automatically.
- **BetterCmdTab** syncs settings both ways with `~/.config/bettercmdtab/config.json`. The installer creates an empty JSON object to opt in when the file is absent. The file stays local, so nothing is created when `~/.config` or the file links into this checkout, and such links are kept and reported. Recorded shortcuts and per-Mac state stay in the app's preferences.
- **VS Code** uses the same tracked `settings.json` from its macOS path and `~/.config/vscode/settings.json`.

Run `bash bin/apply-app-configs` to apply the Thor, BetterCmdTab, VS Code, Blender MCP, and `agy` statusLine changes without the full installer. Use the installer to seed Rectangle and Hyperkey on a fresh setup. If Thor's move stops after staging the configuration, check the reported backup path and rerun with Thor closed. Run `bash tests/app-configs.test.sh` to verify the installer behavior in a temporary home directory.

### App-by-app matrix

| Cask | Live settings |
| --- | --- |
| `ghostty` | `~/.config/ghostty`, read by Ghostty itself |
| `google-chrome` | Native profile. The official override moves the whole profile, so it is not used |
| `visual-studio-code` | Native `settings.json` and `~/.config/vscode/settings.json`, both the tracked file. App state, profiles and databases stay native |
| `onedrive` | Optional cloud storage cask for Home profile (Pro uses pre-installed OneDrive) |
| `keka` | Sandboxed preferences in its container. Nothing to relocate |
| `rectangle` | `defaults` domain seeded from `rectangle/` |
| `bettercmdtab` | `~/.config/bettercmdtab/config.json`, honors an absolute `XDG_CONFIG_HOME` |
| `thor` | `~/.config/thor/apps.json` through a folder link, seeded from `thor/` |
| `hyperkey` | `defaults` domain seeded from `hyperkey/` (Caps Lock → ⌃⌥⇧⌘) |
| `balenaetcher` | Native location, not verified for XDG, so left alone |
| `whatsapp` | Native location, not verified for XDG, so left alone |
| `microsoft-teams` | Native location, not verified for XDG, so left alone |
| `steam` | Native location, not verified for XDG. Its whole profile is never relocated |
| `modrinth` | Native app folder. The official override moves all data, including `app.db`, so it is not used |
| `vorssaint` | Version 3.4.4 only reads `~/.config/vorssaint/settings.plist` at startup and does not write it. It is never seeded, and its native backup may hold private snippets. Use the vendor export only when you want startup overrides |
| `wireshark-app` | Reads `~/.config/wireshark`, per its documentation |

To add a verified future app, find the vendor's documented path or an official XDG setting, check it against the installed version, then add a seed or link function to `macos/app-configs.sh` that never overwrites, a fixture test and a row here. Leave the app native when only a whole-data override exists.

Claude, Claude Code, ChatGPT, Codex, Antigravity, and Antigravity CLI are available as standard Homebrew installs in the app picker. Each app manages its own data directories.

VS Code's "Home" workspace is written to `~/.config/vscode/home.code-workspace` (drag it into the Dock to open VS Code on your home folder).

Most configs in `~/.config` are links, so editing them edits the repo. Commit from here. The local exceptions are `~/.config/thor` and `~/.config/bettercmdtab`, which stay on this Mac.

Anything replaced (an old `~/.zshrc`, `~/.zprofile`, `~/.gitconfig`, `~/.ssh`, `~/.zsh_history`, `~/.vimrc`, ...) is moved to `~/.local/state/dotfiles/backup/<timestamp>/`, never deleted. `~/.config/git/local`, `~/.config/git/personal`, and `~/.config/git/allowed_signers` are machine-local files outside the repo, and the colour files `theme` writes are gitignored.

Only four things the dotfiles set up stay directly in `~/`: `~/.zshenv` (zsh reads it only from there; it points zsh at `~/.config/zsh`), `~/.ssh` (ssh only looks there), `~/.hushlogin` (an empty file that hides the "Last login" line in new terminals; macOS only looks there) and `~/.vscode` (where VS Code keeps extensions by default).

## Keeping Macs in sync

`dots-sync` syncs this repo both ways: it commits every change made on this Mac (one commit, "Update from <Mac name>", listing the files), pulls what other Macs pushed (rebasing your commit on top), pushes, and then applies what came in. Applying re-links the configs, and re-runs the Brewfile, the macOS settings, debloat or the theme only when their files changed, without asking anything (the profile, cloud, network-share, SSH, GitHub, and Apple app steps aren't repeated). `dots-sync --all` re-applies everything; `dots-sync --dry-run` only shows what would be committed and applied. The shell reloads afterwards.

## zsh

`.zshrc` loads `zsh/conf.d/*.zsh` in order:

| File | What |
| --- | --- |
| `00-ghostty` | reloads Ghostty shell integration (sudo `TERMINFO` wrapper, OSC 133, title) across `cls`, `dots-sync` and `exec zsh` |
| `05-theme` | the theme's colours for fzf, autosuggestions and highlighting, `BAT_THEME`, `GLOW_STYLE`; open shells pick up a new theme at their next prompt |
| `10-history` | 50k-line shared history in `~/.local/state/zsh/history` |
| `20-aliases` | `ls`/`ll`/`lt` (eza), `cat` (bat), `top` (htop), `du` (dust), `df` (duf), `trace` (trip), `vi` (nvim), `vs` (VS Code), `g` (git), `lg` (lazygit), `python`/`pip` (python3/pip3), `dev`, `dots`, `..`/`...`/`....`, `mkcd`, `finder` (yazi that leaves you in the folder you quit in), `dots-sync` (commit, pull, push and apply), `brewup`, `zalias`, `zedit`, `cls` |
| `30-completion` | completion with Homebrew's completions, case-insensitive, menu select; `theme <Tab>` lists the themes |
| `40-tools` | zoxide as `cd`; fzf on ⌃T files, ⌥C folders and ⌃G git commits (their hashes go on the command line), and on anything piped into `fzf`; atuin on ⌃R history |
| `85-autosuggest` | history suggestions; → accepts |
| `90-prompt` | starship: blocks for the Mac and you, the folder, git, the project's language and the time, in the theme's colours (icon-free version in Terminal.app) |
| `95-fetch` | fastfetch once per new window, with a dotted ghost for a logo (`DOTFILES_NO_FETCH=1` turns it off) |
| `98-highlight` | syntax highlighting |

`EDITOR` and `VISUAL` are Neovim.

Put machine-specific settings in `zsh/conf.d/local.zsh`; git ignores it.

## Ghostty

JetBrains Mono 12, the theme's colours, and ⌃` toggles a quick terminal from any app (allow Ghostty under System Settings › Privacy & Security › Accessibility). Left ⌥ acts as Alt.

## Cloud SSH (`~/.ssh`)

On **Home Setup**, `~/.ssh` links to `~/My Drive/dot-ssh` (Google Drive **Mirror files** on local APFS so `chmod 700`/`600` works natively). On **Pro Setup**, `~/.ssh` links to `<OneDrive>/dot-ssh` (mark **Always Keep on This Device** in Finder).

## Theme & Doctor Extension Seams

- **`~/.config/dotfiles/theme.d/*`**: `bin/theme` executes every executable hook in this directory with the active theme palette arguments (for example, `second-brain` drops an `obsidian-theme` hook here). Set `THEME_NO_HOOKS=1` to skip hooks.
- **`~/.config/dotfiles/doctor.d/*`**: `bin/dots-doctor` runs every executable health check in this directory (for example, checks dropped by `second-brain`, `agent-skills`, and `lab-vpn`).

## Themes

`theme` opens the Zen-mode Theme & Wallpaper TUI (`bin/theme-tui.py`, also launched at the end of `install.sh` via `theme --select-once`). Use `Tab` or `Ctrl-W` to switch between Themes and Wallpapers, arrow keys / `j`/`k` to preview each item live, `Enter` to apply (keeping the picker open in `theme`, or applying and returning to the installer summary in `theme --select-once`), and `Esc` or `q` to quit. Selecting a theme loads its default wallpaper; selecting a wallpaper changes only the desktop picture. `theme <name>` selects a theme directly, `theme list` lists themes, and `theme apply` reapplies the current theme and wallpaper.

| Family | Variants |
| --- | --- |
| Atlas | Dark survey ink with light Tagus estuary wallpapers |
| Catppuccin | Latte, Frappé, Macchiato, Mocha |
| Everforest | Dark and Light, each Hard, Medium or Soft |
| Gruvbox | Dark and Light, each Hard, Medium or Soft |
| Nord | Nord |
| Rosé Pine | Rosé Pine, Moon, Dawn |
| Tokyo Night | Night, Storm, Moon, Day |

A theme recolours Ghostty, the prompt, zsh, fzf, eza, bat, delta (git diffs), lazygit, atuin, glow, yazi (its flavor and its header), Neovim, Vim, htop (through the terminal's colours) and VS Code (installing its theme extension), and sets macOS to light or dark, the native accent preset for the theme’s main hue, a Finder folder tint using the variant’s accent RGB, yellow text highlights, and a matching wallpaper on every Mission Control Space across all displays. Open Ghostty windows, Neovims and shells change on the spot. Each Mac keeps its own choice (`~/.local/state/dotfiles/theme`). Use `theme wallpaper list` to list image IDs, `theme wallpaper <image>` to select one, and `theme wallpaper current` to show the current image. The `realistic` and `illustrated` shortcuts select the current theme’s default and illustration respectively. Every bundled theme defaults to a photograph. All six Everforest variants use the rocky coastline, and Nord uses the Arctic radar station. Other themes use `wallpapers/realistic/<name>.jpg`, falling back to `wallpapers/<name>.jpg` or a gradient in the theme colours when artwork is missing.

`theme` also updates Google Antigravity desktop (`~/.gemini/config/config.json` and `~/Library/Application Support/Antigravity/app_storage.json` — reopen Antigravity if open to apply), keeps Antigravity CLI inheriting your terminal palette, and updates Antigravity IDE if present. Set `THEME_NO_ANTIGRAVITY=1` to skip this.

`theme` also runs any executable hooks in `~/.config/dotfiles/theme.d/*` (for example, Obsidian theme syncing installed by `second-brain`). Set `THEME_NO_HOOKS=1` to skip hooks.

`theme` also generates a Mailspring UI theme package (`~/Library/Application Support/Mailspring/packages/dotfiles-theme/`), activates it in `config.json`, and clears Mailspring's LESS compile cache (reopen or press `Cmd+R` in Mailspring if open). Set `THEME_NO_MAILSPRING=1` to skip this.

## Editors

- **Neovim** is [LazyVim](https://lazyvim.github.io), with relative line numbers, 2-space indents, the macOS clipboard, no swap files and a transparent background (`nvim/lua/config/options.lua`). Its plugins download on install; `:Lazy` shows and updates them. The colourscheme follows `theme`.
- **Vim** is kept minimal for quick edits (`vim/vimrc`), with its state in `~/.local/state/vim`.
- **VS Code** settings are linked from `vscode/settings.json`; `theme` changes its colour theme there.
