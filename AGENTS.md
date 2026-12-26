# dotfiles

## Project
Lean, standalone XDG-compliant macOS bootstrapper at `~/Developer/dotfiles` (Ghostty, Rex, Starship, Fastfetch, Zsh, curated CLI/GUI tools, 14-theme switcher) with OneDrive (`dot-ssh`) support. Native Swift 6 desktop apps live separately at `~/Developer/desktop-apps`.
- **Entrypoint**: `install.sh` (pre-TUI bootstrap: CLT → Homebrew → optional OneDrive install & GUI setup pause → `~/.ssh` source choice, then launches `bin/install-tui.py` Python 3.9+ stdlib Zen TUI across 8 stages).
- **Subsystems**: `Brewfile`, `Brewfile.apps`, `bin/{install-tui.py,agy-statusline.py,themes,themes-engine.py}`, `themes/palettes.json`, `zsh/`, `ghostty/`, `rex/`, `starship/`, `fastfetch/`, `git/`, `eza/`, `bat/`, `yazi/`, `atuin/`, `htop/`, `glow/`, `lazygit/`, `nvim/`, `vim/`, `wget/`, `trippy/`, `ssh/`, `vscode/`, `macos/{settings,reset-defaults,debloat,agents}.sh`, `macos/{sidebar,default-terminal}.swift`, and `tests/run-all.sh`.

## Commands
Run only these verified commands without asking:
```sh
bash tests/run-all.sh                 # Full CI suite: bash -n, zsh -n, py_compile, swiftc -parse, install.test.sh
bash tests/install.test.sh            # Sandboxed fixture tests (Brewfiles, themes, OneDrive detection, XDG links, git, ssh, uninstall)
./install.sh --demo                   # Safe Zen TUI preview (no system writes)
./install.sh --help                   # Print flags, --uninstall, and DOTFILES_SKIP options
./install.sh --uninstall --yes        # Fast VM reset to macOS defaults (keeps Brew packages; add --purge-brew to remove them)
```

## Done means
- `bash tests/run-all.sh` passes with exit `0` after the final edit (keep Python 3.9 compatibility for `/usr/bin/python3` and Bash 3.2 compatibility for `/bin/bash`).
- Every claim cites verified repo-relative `path:line` anchors and observed command output.

## Never
- Never commit secrets, API keys, tokens, passwords, private keys, or real LAN IPs into tracked files (`git/local`, `git/allowed_signers`, `zsh/conf.d/local.zsh`).
- Never mutate real `~`, `/Applications`, or live macOS `defaults` inside fixture tests.
- Never run `git push` without an explicit user request.
