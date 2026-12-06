# dotfiles

## Project
Pure macOS environment bootstrapper, XDG configuration repository, and 24-theme switcher at `~/Developer/dotfiles` supporting **Home Setup** (Google Drive Mirror) and **Pro Setup** (pre-installed OneDrive + dual GitHub `includeIf` isolation).
- **Entrypoints**: `install.sh` (auto-launches `bin/install-tui.py`, Python 3.9+ stdlib), `bin/theme` (`bin/theme-tui.py`), `bin/dots-sync`, `bin/dots-doctor`, `bin/apply-app-configs`, and `macos/{app-configs,settings,debloat,agents}.sh`.
- **Auto-Bonding Seams**: writes `~/.config/dotfiles/profile` (`PROFILE`, `CLOUD_PROVIDER`, `CLOUD_ROOT`) and executes drop-in hooks in `~/.config/dotfiles/theme.d/*` (`bin/theme`) and `~/.config/dotfiles/doctor.d/*` (`bin/dots-doctor`) installed by sibling repos (`second-brain`, `agent-skills`, `lab-vpn`).
- **Subsystems**: `zsh/` (`.zshenv`, `.zprofile`, `.zshrc`, `conf.d/*.zsh`), `Brewfile` + `Brewfile.apps`, and `tests/run-all.sh` (Python + shell fixture suites, run on `ubuntu-latest` in `.github/workflows/ci.yml`).

## Commands
Run only these verified commands without asking:
```sh
bash tests/run-all.sh                 # Full CI suite: bash -n, zsh -n, py_compile, *.test.py, *.test.sh
python3 -B tests/install-tui.test.py  # Zen TUI, Brewfile catalog, askpass, and .zprofile tests
bash tests/network-share.test.sh      # Prompted LAN network-share mount/link and zero-leak tests
bash tests/profile-git.test.sh        # Home vs Pro profile defaults, Google Drive Mirror check, Pro includeIf isolation
bash tests/app-configs.test.sh        # App configs, Blender MCP, plistlib fallback
bash tests/dots-doctor.test.sh        # Read-only health check + doctor.d/ fixture tests
./install.sh --demo                   # Safe Zen TUI preview (no system writes)
bash bin/dots-doctor                  # Read-only live Mac health check
bash bin/apply-app-configs            # Scoped non-destructive app config apply
```

## Ownership
Non-overlapping tracks for `/swarm` and parallel edits:
- **`installer-tui`**: `install.sh`, `bin/install-tui.py`, `tests/install-tui.test.py`, `tests/network-share.test.sh`, `tests/profile-git.test.sh`
- **`themes`**: `bin/theme`, `bin/theme-tui.py`, `bin/*-theme.py`, `bin/*wallpaper*.py`, `themes/*`, `wallpapers/*`, `tests/theme-tui.test.py`, `tests/*-theme.test.py`
- **`macos-configs`**: `macos/*.sh`, `macos/sidebar.swift`, `bin/apply-app-configs`, `bin/dots-doctor`, `thor/*`, `rectangle/*`, `hyperkey/*`, `vscode/*`, `tests/app-configs.test.sh`, `tests/agents.test.sh`, `tests/dots-doctor.test.sh`
- **`zsh-and-tools`**: `zsh/**` and tracked tool dirs (`ghostty/`, `starship/`, `git/`, `nvim/`, `vim/`, `eza/`, `bat/`, `yazi/`, `atuin/`, `fastfetch/`, `htop/`, `glow/`, `lazygit/`, `wget/`, `trippy/`, `ssh/`)
- **Shared (require `@coordinator` / `@verifier` sign-off)**: `Brewfile`, `Brewfile.apps`, `bin/dots-sync`, `tests/run-all.sh`, `.github/workflows/ci.yml`, `README.md`, `AGENTS.md`, and cross-track interfaces (`install.sh` ↔ `bin/install-tui.py` FD JSON events, `install.sh` ↔ `macos/app-configs.sh` helpers).

## Done means
- `bash tests/run-all.sh` passes with exit `0` after the final edit (keep Python 3.9 compatibility for `/usr/bin/python3` and Bash 3.2 compatibility for `/bin/bash`).
- Every claim cites verified repo-relative `path:line` anchors and observed command output; mark anything unchecked as `unverified`.
- Complete the 4-step Definition of Done review (edge cases, hygiene, scope, verification).

## Never
- Never write secrets, API keys, tokens, passwords, private keys, or real LAN IPs into tracked files (or `zsh/conf.d/local.zsh` if ever tracked).
- Never edit, skip, or delete a test or linter check to make it pass; ask the user first.
- Never run `git push` or destructive system commands without an explicit user request.
- Never edit files outside your assigned track, and never mutate real `~`, `/Applications`, or live macOS `defaults` inside fixture tests.
