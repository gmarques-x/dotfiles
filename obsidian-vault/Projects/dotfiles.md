---
status: active
created: 2026-12-17
updated: 2026-12-17
repo: https://github.com/gmarques-x/dotfiles
local_path: ~/Developer/dotfiles
tags:
  - project
  - macos
  - dotfiles
  - swift
---

# dotfiles

> [!info] Summary
> Lean, XDG-compliant macOS bootstrapper with a zero-dependency Python Zen TUI, two native Swift 6 menu-bar apps (**Core.app** and **VPN.app**), a 14-theme switcher, OneDrive `dot-ssh` integration, Obsidian baseline vault seeding, and a one-command `--uninstall` VM reset loop.

- **Repository:** [gmarques-x/dotfiles](https://github.com/gmarques-x/dotfiles) (`~/Developer/dotfiles`)
- **Related:** [[agent-skills]] (shares `bin/install-tui.py` Zen TUI protocol and registers a health check under `~/.config/dotfiles/doctor.d/agent-skills`)

---

## Architecture & Install Flow

```mermaid
flowchart LR
    A["Pre-TUI Bootstrap"] --> B["Zen TUI (install-tui.py)"]
    B --> C["Brewfile & Brewfile.apps"]
    B --> D["Swift Apps (Core & VPN)"]
    B --> E["XDG Symlinks & Configs"]
    B --> F["SSH, Git & GitHub"]
    B --> G["macOS Settings, Debloat & Shell"]
```

1. **Pre-TUI Bootstrap (plain terminal):** Apple Command Line Tools → clone/update `~/Developer/dotfiles` → Homebrew → optional OneDrive install (with GUI pause) & `~/.ssh` source choice.
2. **Zen TUI (`bin/install-tui.py`, Python 3.9+ stdlib, 9 stages):**
   1. **Apps & Command-Line Tools** — interactive picker over `Brewfile.apps` and `Brewfile`
   2. **Core & VPN Apps** — builds, signs, and installs `Core.app` and `VPN.app` into `/Applications`
   3. **XDG Folders & Configs** — symlinks `~/.zshenv` and `~/.config/<tool> → ~/Developer/dotfiles/<tool>`, keeps `~/.config/git/` a real dir, links VS Code settings, `agy-statusline`, `themes`, sets up Obsidian (`~/.config/obsidian ← ~/Notes/.obsidian` + baseline vault seed from `obsidian-vault/`), imports zsh history into Atuin, syncs Yazi & LazyVim
   4. **`~/.ssh` Setup** — maps `~/.ssh` to OneDrive `dot-ssh`, a custom folder, or local `~/.ssh` with `700`/`600` permissions
   5. **Git & GitHub** — configures machine-local `~/.config/git/local` & `allowed_signers`, `gh` auth, macOS Keychain SSH key, and GitHub auth + signing keys
   6. **macOS Settings** — `macos/settings.sh` (Dock, Finder, `sidebar.swift`, keyboard, trackpad, displays, firewall, `pmset`)
   7. **Privacy & Debloat** — `macos/debloat.sh` + disables 17 unused Apple background agents via `macos/agents.sh`
   8. **Remove Apple Apps** — optional Trash removal of GarageBand, iMovie, Keynote, Numbers, Pages
   9. **Shell & Finish** — sets `/bin/zsh` default shell, sets **Rex** (`Rex.app`) as system-wide default terminal via `macos/default-terminal.swift`, and updates today's Obsidian daily note (`Daily/YYYY-MM-DD.md`) with the install summary

> [!tip] Safe Re-runs & Backups
> `install.sh` is idempotent and never deletes replaced files—anything moved aside is archived under `~/.local/state/dotfiles/backup/<timestamp>/`.

---

## Native Swift 6 Apps

Built with `apps/build-app.sh <Core|VPN> [--debug|--release] [--install] [--make-cert]` (macOS 15+, Swift 6). Creating the `"Dotfiles Local"` signing cert once keeps macOS TCC permissions (Accessibility & Screen Recording) intact across rebuilds.

### Core.app (`apps/Core`)
Replaces Rectangle, Hyperkey, Thor, and AltTab in one native menu-bar app:
- **Modules:** `CoreConfig`, `CoreEventEngine`, `CoreHyperkey` (+ `CoreHIDGuard` crash-recovery companion), `CoreWindows`, `CoreLauncher`, `CoreSwitcher` (ScreenCaptureKit previews), `CoreUI`, `CoreApp`
- **Tracked config:** `core/config.json` (auto-disables conflicting macOS shortcuts, launches at login, quick-tap Hyperkey → Caps Lock within 200ms)

| Category | Shortcut | Action |
| :--- | :--- | :--- |
| **Window Halves** | `hyper+h` / `hyper+l` / `hyper+k` / `hyper+j` | Left / Right / Top / Bottom half |
| **Quarters** | `hyper+u` / `hyper+o` / `hyper+n` / `hyper+,` | Top-left / Top-right / Bottom-left / Bottom-right |
| **Sizing & Center** | `hyper+return` / `hyper+m` / `hyper+c` / `hyper+i` | Maximize / Almost Maximize / Center / Center Third |
| **Resize & Undo** | `hyper+=` / `hyper+-` / `hyper+delete` | Larger / Smaller / Restore |
| **Spaces & Displays** | `hyper+'` / `hyper+\` and `hyper+1` / `hyper+2` | Prev/Next Desktop and Prev/Next Display |
| **App Launcher** | `hyper+w` `a` `s` `z` `x` `e` | Finder, Chrome, Mail, Rex, Antigravity, VS Code |

### VPN.app (`apps/VPN`)
- WireGuard menu-bar manager supporting `.conf` and encrypted `.conf.enc` profiles (`VPNCore`, `VPNUI`, `VPNApp`).

---

## Subsystems & Tooling

- **Theme Switcher (`bin/themes`, `bin/themes-engine.py`, `themes/palettes.json`):** 14 dark & light palettes (`everforest-dark` default) applied atomically across **Ghostty**, **Rex**, and 12 CLI tools without touching macOS system appearance or wallpaper.
- **GUI Apps (`Brewfile.apps`):** Ghostty, Rex (default terminal), Google Chrome (default browser), VS Code, gcloud CLI, Google Gemini, Antigravity + `agy` CLI (with `bin/agy-statusline.py`), Blender, Obsidian.
- **CLI & Dev Stack (`Brewfile`):** JetBrains Mono font, Starship, Fastfetch, Zsh (modular `zsh/conf.d/00-98*.zsh`), Git + Delta + `gh`, Atuin, Eza, Bat, Zoxide, Fzf, Ripgrep, Fd, Jq, Htop, Dust, Duf, Glow, Neovim (LazyVim), Lazygit, Python, Node, Trippy, Nmap, Ipcalc, WireGuard tools, Yazi (+ preview helpers).
- **Obsidian (`obsidian/` & `obsidian-vault/`):** Core-only plugins + Minimal theme (`obsidian/themes/Minimal/`), linked to `~/.config/obsidian` and bridged to `~/Notes/.obsidian`. Baseline vault folders, templates, `Projects.base`, and starter project notes seed copy-if-missing from `obsidian-vault/`, and `install.sh` logs each run into `Daily/YYYY-MM-DD.md`.
- **macOS (`macos/`):** `settings.sh`, `sidebar.swift`, `default-terminal.swift`, `debloat.sh`, `agents.sh`, `reset-defaults.sh`.

---

## Key Commands & Overrides

```sh
# Verification & tests
bash tests/run-all.sh                  # Full CI: bash -n, zsh -n, py_compile, swiftc -parse, install.test.sh
bash tests/install.test.sh             # Sandboxed fixture tests (never mutates real ~ or defaults)
(cd apps/Core && swift test)           # Core Swift package tests
(cd apps/VPN && swift test)            # VPN Swift package tests

# Installer & VM reset loop
./install.sh --demo                    # Safe Zen TUI preview (zero system writes)
./install.sh --plain                   # Classic line-by-line output
./install.sh --uninstall --yes         # Fast VM reset (keeps Homebrew packages; add --purge-brew to remove)
bash apps/build-app.sh Core --release  # Build Core.app (same for VPN)
```

Useful env vars: `OBSIDIAN_VAULT`, `DOTFILES_SKIP`, `DOTFILES_SSH_MODE` (`onedrive|custom|local`), `CLOUD_ROOT`, `DOTFILES_SIGN_IDENTITY`, `DOTFILES_NONINTERACTIVE=1`.

> [!warning] Guardrails
> - Keep `install.sh` Bash 3.2 compatible (`/bin/bash`) and Python scripts Python 3.9+ stdlib only.
> - Never commit secrets, keys, real LAN IPs, or machine-local files (`git/local`, `git/allowed_signers`, `zsh/conf.d/local.zsh`).
> - Never mutate real `~`, `/Applications`, or live `defaults` inside fixture tests.

---

## Next Steps
- [ ] Keep `Core.app`, `VPN.app`, and curated Brewfiles lean across macOS updates
- [ ] Re-test full fresh-VM install & `--uninstall --yes` reset loop after major changes

## Log
- [[2026-12-17]] — Added `obsidian/` core-only config + Minimal theme, `obsidian-vault/` baseline seed, and daily install log wiring in `install.sh`.
