# dotfiles

A lean, fully XDG-compliant macOS bootstrapper (**Ghostty**, **Rex**, **Starship**, **Fastfetch**, and **Zsh**), OneDrive (`dot-ssh`) integration, an interactive **Zen TUI**, and a one-command `--uninstall` reset for fast VM testing.

## Quick Start (Fresh Mac)

```sh
curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
```

Preview the Zen TUI safely without modifying the system:

```sh
./install.sh --demo
```

## How `install.sh` Works

### Pre-TUI Bootstrap (Plain Terminal)
1. **Apple Command Line Tools** — installs `xcode-select` (`git`, compilers, `python3`).
2. **Clone / Update Repo** — clones into `~/Developer/dotfiles` when run via `curl`.
3. **Homebrew** — installs Homebrew if missing and loads `brew shellenv`.
4. **OneDrive & `~/.ssh` Source** — checks if **OneDrive** is already installed; if not, proposes to install (`onedrive` cask) or skip, and pauses after launching OneDrive so you can finish GUI setup. When OneDrive is installed, checks for a `dot-ssh` folder inside it and prompts whether to map it to `~/.ssh`, choose another source folder, or use a local `~/.ssh` folder not mapped from anywhere.

### Inside the Zen TUI (`bin/install-tui.py`)
1. **Apps & Command-Line Tools** — interactive checklist over `Brewfile.apps` and `Brewfile` (all items pre-selected; Space toggles, `/` filters, Enter installs):
   - **Terminal Core:** `ghostty`, `rex-app` (`Rex.app` + `rex` CLI), `fastfetch`, `starship`, `font-jetbrains-mono`, `zsh-autosuggestions`, `zsh-syntax-highlighting`, `zsh-completions`
   - **Shell, Git & Everyday CLI:** `git`, `git-delta`, `gh`, `atuin`, `eza`, `bat`, `zoxide`, `fzf`, `ripgrep`, `fd`, `jq`, `wget`, `watch`, `htop`, `dust`, `duf`, `glow`, `defaultbrowser`, `displayplacer`
   - **Editors, Dev, Network & Yazi:** `neovim` (+ LazyVim), `tree-sitter-cli`, `lazygit`, `python`, `node`, `trippy`, `nmap`, `ipcalc`, `wireguard-tools`, `yazi` (+ `poppler`, `sevenzip`, `resvg`, `ffmpeg`, `imagemagick`)
   - **GUI Apps:** `google-chrome` (set as default browser), `visual-studio-code`, `gcloud-cli`, `google-gemini`, `antigravity`, `antigravity-cli` (+ `agy-statusline`), `blender`, `obsidian`
2. **Core & VPN Apps** — builds and installs the native Swift 6 menu-bar apps (`Core.app` for Hyperkey + `CoreHIDGuard` crash recovery, window snapping/spaces, launcher, and `Cmd+Tab` window switcher; `VPN.app` for WireGuard profile management) into `/Applications` via `apps/build-app.sh`.
3. **XDG Folders & Config Symlinks** — creates `~/.config`, `~/.cache`, `~/.local/{bin,share,state}`, and `~/Developer`; symlinks `~/.zshenv` and all tracked app configs into `~/.config/<tool> → ~/Developer/dotfiles/<tool>`; keeps `~/.config/git/` a real directory (machine-local `local` & `allowed_signers` stay untracked); links VS Code `settings.json` + `~/.local/bin/agy-statusline`; backs up legacy `~/.*` files; imports zsh history into Atuin; and syncs Yazi + LazyVim plugins.
4. **`~/.ssh` Setup** — symlinks `~/.ssh` to `<OneDrive>/dot-ssh` or your chosen source folder (or keeps a local `~/.ssh`), copies `ssh/config` if missing, and enforces `700`/`600` permissions.
5. **Git & GitHub** — writes `~/.config/git/local` & `allowed_signers`, authenticates `gh` (HTTPS web flow), loads `id_ed25519` into macOS Keychain, and uploads `authentication` + `signing` keys to GitHub.
6. **macOS Settings** — runs `macos/settings.sh` (Dock, Finder, sidebar via `macos/sidebar.swift`, keyboard, trackpad, displays, firewall, `pmset`).
7. **Privacy & Debloat** — runs `macos/debloat.sh` and disables 17 unused Apple background agents via `macos/agents.sh`.
8. **Remove Apple Apps** — scans GarageBand (+ sound libraries if Logic Pro is absent), iMovie, Keynote, Numbers, and Pages and confirms before moving them to `~/.Trash`.
9. **Shell & Finish** — ensures `/bin/zsh` is the default shell, sets **Rex** (`Rex.app`) as the system-wide default terminal via `macos/default-terminal.swift` (LaunchServices UTIs & URL schemes, plus VS Code external terminal and `$TERMINAL`), and displays any remaining manual steps (including enabling `Core.app` Accessibility and optional Screen Recording).

## Repository Layout

- `install.sh` — bootstrap, Zen TUI worker, and `--uninstall` reset entrypoint
- `apps/` — native Swift 6 macOS menu-bar apps (`Core` with `CoreHIDGuard`, `VPN`), icon generators, and `build-app.sh` bundler/code-signer (`apps/build-app.sh <Core|VPN> [--debug|--release] [--install] [--make-cert]`)
- `Brewfile` & `Brewfile.apps` — curated CLI tools, JetBrains Mono font, and GUI casks
- `bin/` — `install-tui.py` (Python 3.9+ stdlib Zen TUI), `agy-statusline.py`, and `themes` / `themes-engine.py` (14-theme switcher for Ghostty, Rex & CLI apps)
- `themes/` — `palettes.json` (14 dark & light palettes for `themes`)
- `zsh/`, `ghostty/`, `rex/`, `starship/`, `fastfetch/`, `git/`, `eza/`, `bat/`, `yazi/`, `atuin/`, `htop/`, `glow/`, `lazygit/`, `nvim/`, `vim/`, `wget/`, `trippy/`, `ssh/`, `vscode/`, `obsidian/` — XDG configs (including `rex/apply.sh` delegating to `themes --only rex` and `obsidian/` bridged to `~/Notes/.obsidian`)
- `macos/` — `settings.sh`, `sidebar.swift`, `default-terminal.swift`, `debloat.sh`, `agents.sh`, and `reset-defaults.sh`
- `tests/` — `run-all.sh` and sandboxed fixture suite `install.test.sh`

## Flags, Overrides & VM Reset Loop

- `./install.sh --demo` — safe animated TUI preview (zero system writes)
- `./install.sh --plain` — classic line-by-line output (skip TUI)
- `./install.sh --uninstall` — unlink owned `dotfiles` symlinks, restore Core-managed shortcuts & remove `Core.app`/`VPN.app`, restore backups, reset macOS settings/debloat to Apple defaults, and re-enable all 17 Apple agents (keeps Homebrew & packages for fast VM re-runs; never deletes OneDrive `dot-ssh` files)
- `./install.sh --uninstall --yes` — fast one-command VM reset (skips confirmation prompt)
- `./install.sh --uninstall --purge-brew --yes` — full reset including uninstalling `Brewfile` & `Brewfile.apps` packages
- `DOTFILES_INSTALL_ONEDRIVE=1|0` — pre-answer the OneDrive installation prompt when OneDrive is missing
- `DOTFILES_SSH_MODE=onedrive|custom|local` & `DOTFILES_SSH_SOURCE=/path` — pre-select `~/.ssh` mode (OneDrive, custom folder, or local `~/.ssh`)
- `CLOUD_ROOT=/path` / `CLOUD_SSH_DIR=dot-ssh` — override OneDrive sync root or SSH folder name
- `DOTFILES_SKIP="cloud brew apps configs ssh github macos debloat trash shell" ./install.sh` — skip specific stages
- `DOTFILES_SIGN_IDENTITY="Dotfiles Local"` — override code-signing identity for `apps/build-app.sh` (create `"Dotfiles Local"` once with `./apps/build-app.sh --make-cert` so macOS TCC permissions survive rebuilds)
- `DOTFILES_NONINTERACTIVE=1 ./install.sh` — run without prompts

Replaced files are never deleted; they are moved to `~/.local/state/dotfiles/backup/<timestamp>/`.

## Testing

```sh
bash tests/run-all.sh
```
