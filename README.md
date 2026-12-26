# dotfiles

A lean, fast, fully XDG-compliant macOS bootstrapper with an interactive **Zen TUI**, a 14-theme switcher (**Ghostty**, **Rex**, 12 CLI tools, **VS Code**, **Chrome**, **Antigravity**, desktop wallpapers & live XDG palette export), OneDrive (`dot-ssh`) integration, and a one-command `--uninstall` reset for fast VM testing.

Related:
- `~/Developer/desktop-apps` — standalone native Swift 6 macOS apps (`Core`, `VPN`, `Files`, `Editor`, `CommandCenter`) with their own selective installer (`./install.sh`), optionally reading `$XDG_STATE_HOME/dotfiles/theme.json` for live theme sync.
- [gmarques-x/agent-skills](https://github.com/gmarques-x/agent-skills) — shares the `bin/install-tui.py` Zen TUI protocol and registers a health check under `~/.config/dotfiles/doctor.d/agent-skills`.

## Quick Start (Fresh Mac)

```sh
curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
```

Preview the Zen TUI safely without modifying the system:

```sh
./install.sh --demo
```

## Architecture & How `install.sh` Works

```mermaid
flowchart LR
    A["Pre-TUI Bootstrap"] --> B["Zen TUI (install-tui.py)"]
    B --> C["Brewfile & Brewfile.apps"]
    B --> D["XDG Symlinks & Configs"]
    B --> E["SSH, Git & GitHub"]
    B --> F["macOS Settings, Debloat & Shell"]
```

### Pre-TUI Bootstrap (Plain Terminal)
1. **Apple Command Line Tools** — installs `xcode-select` (`git`, compilers, `python3`).
2. **Clone / Update Repo** — clones into `~/Developer/dotfiles` when run via `curl`.
3. **Homebrew** — installs Homebrew if missing and loads `brew shellenv`.
4. **OneDrive & `~/.ssh` Source** — checks if **OneDrive** is already installed; if not, proposes to install (`onedrive` cask) or skip, and pauses after launching OneDrive so you can finish GUI setup. When OneDrive is installed, checks for a `dot-ssh` folder inside it and prompts whether to map it to `~/.ssh`, choose another source folder, or use a local `~/.ssh` folder not mapped from anywhere.

### Inside the Zen TUI (`bin/install-tui.py`, 8 Stages)
1. **Apps & Command-Line Tools** — interactive checklist over `Brewfile.apps` and `Brewfile` (all items pre-selected; Space toggles, `/` filters, Enter installs):
   - **Terminal Core:** `ghostty`, `rex-app` (`Rex.app` + `rex` CLI), `fastfetch`, `starship`, `font-jetbrains-mono`, `zsh-autosuggestions`, `zsh-syntax-highlighting`, `zsh-completions`
   - **Shell, Git & Everyday CLI:** `git`, `git-delta`, `gh`, `atuin`, `eza`, `bat`, `zoxide`, `fzf`, `ripgrep`, `fd`, `jq`, `wget`, `watch`, `htop`, `dust`, `duf`, `glow`, `defaultbrowser`, `displayplacer`
   - **Editors, Dev, Network & Yazi:** `neovim` (+ LazyVim), `tree-sitter-cli`, `lazygit`, `python`, `node`, `trippy`, `nmap`, `ipcalc`, `yazi` (+ `poppler`, `sevenzip`, `resvg`, `ffmpeg`, `imagemagick`)
   - **GUI Apps:** `google-chrome` (set as default browser), `visual-studio-code`, `gcloud-cli`, `google-gemini`, `antigravity`, `antigravity-cli` (+ `agy-statusline`), `blender` (when selected, installs `uv`, registers `mcp-for-blender` in `~/.gemini/config/mcp_config.json`, and installs/enables the `MCP for Blender` addon)
2. **XDG Folders & Config Symlinks** — creates `~/.config`, `~/.cache`, `~/.local/{bin,share,state}`, and `~/Developer`; symlinks `~/.zshenv` and all tracked app configs into `~/.config/<tool> → ~/Developer/dotfiles/<tool>`; keeps `~/.config/git/` a real directory (machine-local `local` & `allowed_signers` stay untracked); links VS Code `settings.json`, `~/.local/bin/agy-statusline`, and `~/.local/bin/themes`; backs up legacy `~/.*` files; imports zsh history into Atuin; applies the active theme; and syncs Yazi + LazyVim plugins.
3. **`~/.ssh` Setup** — symlinks `~/.ssh` to `<OneDrive>/dot-ssh` or your chosen source folder (or keeps a local `~/.ssh`), copies `ssh/config` if missing, and enforces `700`/`600` permissions.
4. **Git & GitHub** — writes `~/.config/git/local` & `allowed_signers`, authenticates `gh` (HTTPS web flow), loads `id_ed25519` into macOS Keychain, and uploads `authentication` + `signing` keys to GitHub.
5. **macOS Settings** — runs `macos/settings.sh` (Dock, Finder, sidebar via `macos/sidebar.swift`, keyboard, trackpad, displays, firewall, `pmset`).
6. **Privacy & Debloat** — runs `macos/debloat.sh` and disables 17 unused Apple background agents via `macos/agents.sh`.
7. **Remove Apple Apps** — scans GarageBand (+ sound libraries if Logic Pro is absent), iMovie, Keynote, Numbers, and Pages and confirms before moving them to `~/.Trash`.
8. **Shell & Finish** — ensures `/bin/zsh` is the default shell, sets **Rex** (`Rex.app`) as the system-wide default terminal via `macos/default-terminal.swift` (LaunchServices UTIs & URL schemes, plus VS Code external terminal and `$TERMINAL`), and displays any remaining manual steps.

> [!TIP]
> `install.sh` is idempotent and never deletes replaced files—anything moved aside is archived under `~/.local/state/dotfiles/backup/<timestamp>/`.

## Repository Layout

- `install.sh` — bootstrap, Zen TUI worker, and `--uninstall` reset entrypoint
- `Brewfile` & `Brewfile.apps` — curated CLI tools, JetBrains Mono font, and essential GUI casks
- `bin/` — `install-tui.py` (Python 3.9+ stdlib Zen TUI), `agy-statusline.py`, and `themes` / `themes-engine.py` (14-theme switcher for Ghostty, Rex, CLI apps, VS Code, Google Chrome, Antigravity, `$XDG_STATE_HOME/dotfiles/theme.json`, macOS wallpaper, Finder folder tint & black-outlined pointer fill; load `~/.config/chrome/theme` once via `chrome://extensions` Developer Mode for exact Chrome palette colors)
- `themes/` — `palettes.json` (14 dark & light palettes for `themes`, default `everforest-dark`) and `wallpapers/` (14 bespoke theme-matched desktop wallpapers applied across all Spaces & Displays via macOS `WallpaperAgent`)
- `zsh/`, `ghostty/`, `rex/`, `starship/`, `fastfetch/`, `git/`, `eza/`, `bat/`, `yazi/`, `atuin/`, `htop/`, `glow/`, `lazygit/`, `nvim/`, `vim/`, `wget/`, `trippy/`, `ssh/`, `vscode/` — XDG configs (including `rex/apply.sh` delegating to `themes --only rex`)
- `macos/` — `settings.sh`, `sidebar.swift`, `default-terminal.swift`, `debloat.sh`, `agents.sh`, and `reset-defaults.sh`
- `tests/` — `run-all.sh` and sandboxed fixture suite `install.test.sh`

## Flags, Overrides & VM Reset Loop

- `./install.sh --demo` — safe animated TUI preview (zero system writes)
- `./install.sh --plain` — classic line-by-line output (skip TUI)
- `./install.sh --uninstall` — unlink owned `dotfiles` symlinks, restore backups, reset macOS settings/debloat to Apple defaults, and re-enable all 17 Apple agents (keeps Homebrew & packages for fast VM re-runs; never deletes OneDrive `dot-ssh` files)
- `./install.sh --uninstall --yes` — fast one-command VM reset (skips confirmation prompt)
- `./install.sh --uninstall --purge-brew --yes` — full reset including uninstalling `Brewfile` & `Brewfile.apps` packages
- `DOTFILES_INSTALL_ONEDRIVE=1|0` — pre-answer the OneDrive installation prompt when OneDrive is missing
- `DOTFILES_SSH_MODE=onedrive|custom|local` & `DOTFILES_SSH_SOURCE=/path` — pre-select `~/.ssh` mode (OneDrive, custom folder, or local `~/.ssh`)
- `CLOUD_ROOT=/path` / `CLOUD_SSH_DIR=dot-ssh` — override OneDrive sync root or SSH folder name
- `DOTFILES_SKIP="cloud brew configs ssh github macos debloat trash shell" ./install.sh` — skip specific stages
- `DOTFILES_NONINTERACTIVE=1 ./install.sh` — run without prompts

## Testing & Guardrails

```sh
bash tests/run-all.sh                  # Full CI: bash -n, zsh -n, py_compile, swiftc -parse, install.test.sh
bash tests/install.test.sh             # Sandboxed fixture tests (never mutates real ~ or defaults)
```

- Bash 3.2 compatible (`/bin/bash`) and Python 3.9+ stdlib only (`/usr/bin/python3`).
- Machine-local secrets and overrides (`git/local`, `git/allowed_signers`, `zsh/conf.d/local.zsh`) are never committed.
