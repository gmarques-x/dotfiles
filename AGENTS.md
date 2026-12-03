# dotfiles

## Project
macOS environment bootstrapper, XDG configuration repository, and 24-theme switcher at `~/Developer/dotfiles`.
- **Entrypoints**: `install.sh` (auto-launches `bin/install-tui.py`, Python 3.9+ stdlib), `bin/theme` (`bin/theme-tui.py`), `bin/dots-sync`, `bin/dots-doctor`, `bin/second-brain-backup`, `bin/apply-app-configs`, and `macos/{app-configs,settings,debloat,agents}.sh`.
- **Subsystems**: `zsh/` (`.zshenv`, `.zprofile`, `.zshrc`, `conf.d/*.zsh`), `lab-vpn/` (Swift WireGuard menu bar app), `Brewfile` + `Brewfile.apps`, and `tests/run-all.sh` (7 Python + 5 shell fixture suites, run on `ubuntu-latest` in `.github/workflows/ci.yml`).

## Commands
Run only these verified commands without asking:
```sh
bash tests/run-all.sh                 # Full CI suite: bash -n, zsh -n, py_compile, 7 *.test.py, 5 *.test.sh
python3 -B tests/install-tui.test.py  # Zen TUI, Brewfile catalog, askpass, and .zprofile tests
bash tests/app-configs.test.sh        # App configs, Blender MCP, Antigravity links, plistlib fallback
bash tests/dots-doctor.test.sh        # Read-only health check fixture tests
./install.sh --demo                   # Safe Zen TUI preview (no system writes)
bash bin/dots-doctor                  # Read-only live Mac health check
bash bin/apply-app-configs            # Scoped non-destructive app config apply
```

## Ownership
Non-overlapping tracks for `/swarm` and parallel edits:
- **`installer-tui`**: `install.sh`, `bin/install-tui.py`, `tests/install-tui.test.py`, `tests/seedvault-mount.test.sh`
- **`themes`**: `bin/theme`, `bin/theme-tui.py`, `bin/*-theme.py`, `bin/*wallpaper*.py`, `themes/*`, `wallpapers/*`, `tests/theme-tui.test.py`, `tests/*-theme.test.py`
- **`macos-configs`**: `macos/*.sh`, `macos/sidebar.swift`, `bin/apply-app-configs`, `bin/dots-doctor`, `thor/*`, `rectangle/*`, `hyperkey/*`, `vscode/*`, `tests/app-configs.test.sh`, `tests/agents.test.sh`, `tests/dots-doctor.test.sh`
- **`zsh-and-tools`**: `zsh/**` and tracked tool dirs (`ghostty/`, `starship/`, `git/`, `nvim/`, `vim/`, `eza/`, `bat/`, `yazi/`, `atuin/`, `fastfetch/`, `htop/`, `glow/`, `lazygit/`, `wget/`, `trippy/`, `ssh/`)
- **`second-brain-sync`**: `bin/second-brain-backup`, `bin/second-brain-sync.py`, `bin/agy-statusline.py`, `tests/second-brain-backup.test.sh`, `tests/second-brain-sync.test.py`, `tests/agy-statusline.test.py`
- **`lab-vpn`**: `lab-vpn/**` (macOS-only standalone checks: `bash lab-vpn/test.sh && bash lab-vpn/build.sh`)
- **Shared (require `@coordinator` / `@verifier` sign-off)**: `Brewfile`, `Brewfile.apps`, `bin/dots-sync`, `tests/run-all.sh`, `.github/workflows/ci.yml`, `README.md`, `AGENTS.md`, and cross-track interfaces (`install.sh` ↔ `bin/install-tui.py` FD JSON events, `install.sh` ↔ `macos/app-configs.sh` helpers).

## Done means
- `bash tests/run-all.sh` passes with exit `0` after the final edit (keep Python 3.9 compatibility for `/usr/bin/python3` and Bash 3.2 compatibility for `/bin/bash`).
- Every claim cites verified repo-relative `path:line` anchors and observed command output; mark anything unchecked as `unverified`.
- Complete the 4-step Definition of Done review (edge cases, hygiene, scope, verification).

## Never
- Never write secrets, API keys, tokens, passwords, or private keys into the repo (or `zsh/conf.d/local.zsh` if ever tracked).
- Never edit, skip, or delete a test or linter check to make it pass; ask the user first.
- Never run `git push` or destructive system commands without an explicit user request.
- Never edit files outside your assigned track, and never mutate real `~`, `/Applications`, or live macOS `defaults` inside fixture tests.
