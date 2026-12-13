# dotfiles

A lean, fully XDG-compliant macOS bootstrapper with your exact **Tokyo Night Storm** terminal look & feel baked in (Ghostty + Rex + Starship + Fastfetch + Zsh) — zero theme-switcher overhead, zero Pro/OneDrive complexity, and zero unused desktop apps.

## Quick Start (Fresh Mac)

```sh
curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
```

Or preview the Zen TUI safely without modifying anything:

```sh
./install.sh --demo
```

## What `install.sh` Does

### Pre-TUI Bootstrap (Plain Terminal)
1. **Apple Command Line Tools** — installs `xcode-select` (git, compilers, `python3`).
2. **Clone / Update Repo** — clones into `~/Developer/dotfiles` if run via `curl`.
3. **Homebrew** — installs Homebrew if missing and loads `brew shellenv`.
4. **Google Drive (Mirror Files)** — installs `google-drive`, enables `AutoStartOnLogin`, opens Google Drive, and pauses with instructions to enable **Settings → Preferences → Google Drive → Mirror files** (`~/My Drive`) so `~/.ssh` gets real local APFS `chmod 600` permissions.

### Inside the Zen TUI (`bin/install-tui.py`)
1. **Apps & Command-Line Tools** — interactive checklist over `Brewfile.apps` and `Brewfile` (all pre-selected):
   - **Terminal Core:** `ghostty`, `rex-app` (`Rex.app` + `rex` CLI), `fastfetch`, `starship`, `font-jetbrains-mono`, `zsh-autosuggestions`, `zsh-syntax-highlighting`, `zsh-completions`
   - **Shell, Git & Everyday CLI:** `git`, `git-delta`, `gh`, `atuin`, `eza`, `bat`, `zoxide`, `fzf`, `ripgrep`, `fd`, `jq`, `wget`, `watch`, `htop`, `dust`, `duf`, `glow`, `defaultbrowser`, `displayplacer`
   - **Editors, Dev, Network & Yazi:** `neovim` (+ LazyVim), `tree-sitter-cli`, `lazygit`, `python`, `node`, `trippy`, `nmap`, `ipcalc`, `wireguard-tools`, `yazi` (+ `poppler`, `sevenzip`, `resvg`, `ffmpeg`, `imagemagick`)
   - **GUI Apps:** `google-chrome` (default browser), `visual-studio-code`, `gcloud-cli`, `google-gemini`, `antigravity`, `antigravity-cli` (+ `agy-statusline`)
2. **XDG Folders & Config Symlinks** — sets up `~/.config`, `~/.cache`, `~/.local/{bin,share,state}`, `~/Developer`, links `~/.zshenv` and every tool config into `~/.config/<tool> → ~/Developer/dotfiles/<tool>`, keeps `~/.config/git/` a real dir (machine-local `local` & `allowed_signers`), backs up legacy `~/.*` files, imports zsh history into Atuin, and syncs Yazi + LazyVim plugins.
3. **`~/.ssh` in Google Drive** — symlinks `~/.ssh → ~/My Drive/dot-ssh`, copies `ssh/config` if missing, and enforces `700`/`600` permissions.
4. **Git & GitHub** — configures `~/.config/git/local` & `allowed_signers`, logs into `gh` (web HTTPS), loads `id_ed25519` into macOS Keychain, and uploads authentication + signing keys to GitHub.
5. **macOS Settings** — runs `macos/settings.sh` (Dock, Finder, keyboard, displays, firewall, `pmset`).
6. **Privacy & Debloat** — runs `macos/debloat.sh` and `macos/agents.sh`.
7. **Remove Apple Apps** — scans GarageBand, iMovie, Keynote, Numbers, and Pages and confirms before moving them to Trash.
8. **Shell & Finish** — ensures `/bin/zsh` is the default shell and prints any remaining manual steps.

## Flags & Overrides

- `./install.sh --demo` — safe animated TUI preview (zero writes)
- `./install.sh --plain` — classic line-by-line output (skip TUI)
- `./install.sh --uninstall` — revert `dotfiles` symlinks, restore backups, reset macOS settings/debloat to Apple defaults, and re-enable all 17 Apple agents (keeps Homebrew & installed packages for fast VM re-runs; never deletes Google Drive `dot-ssh` files)
- `./install.sh --uninstall --yes` — fast one-command VM reset (skips confirmation prompt)
- `./install.sh --uninstall --purge-brew --yes` — full reset including uninstalling `Brewfile` & `Brewfile.apps` packages
- `DOTFILES_SKIP="cloud brew configs ssh github macos debloat trash shell" ./install.sh` — skip specific stages
- `DOTFILES_NONINTERACTIVE=1 ./install.sh` — run without prompts

Replaced files are never deleted; they are moved to `~/.local/state/dotfiles/backup/<timestamp>/`.

## Testing

```sh
bash tests/run-all.sh
```
