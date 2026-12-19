# dotfiles

## Project
Lean, standalone XDG-compliant macOS bootstrapper at `~/Developer/dotfiles` (Ghostty, Rex, Starship, Fastfetch, Zsh) with OneDrive (`dot-ssh`) support.
- **Entrypoint**: `install.sh` (pre-TUI bootstrap: CLT → Homebrew → optional OneDrive install & GUI setup pause → `~/.ssh` source choice, then launches `bin/install-tui.py` Python 3.9+ stdlib Zen TUI).
- **Subsystems**: `Brewfile`, `Brewfile.apps`, `apps/{Core,VPN,Files,Editor,CommandCenter,build-app.sh}`, `bin/{install-tui.py,agy-statusline.py,themes,themes-engine.py}`, `themes/palettes.json`, `zsh/`, `ghostty/`, `rex/`, `starship/`, `fastfetch/`, `git/`, `eza/`, `bat/`, `yazi/`, `atuin/`, `htop/`, `glow/`, `lazygit/`, `nvim/`, `vim/`, `wget/`, `trippy/`, `ssh/`, `vscode/`, `obsidian/`, `obsidian-vault/`, `macos/{settings,reset-defaults,debloat,agents}.sh`, `macos/{sidebar,default-terminal}.swift`, and `tests/run-all.sh`.

## Commands
Run only these verified commands without asking:
```sh
bash tests/run-all.sh                 # Full CI suite: bash -n, zsh -n, py_compile, install.test.sh
bash tests/install.test.sh            # Sandboxed fixture tests (Brewfiles, OneDrive detection, XDG links, git, ssh, uninstall)
./install.sh --demo                   # Safe Zen TUI preview (no system writes)
./install.sh --help                   # Print flags, --uninstall, and DOTFILES_SKIP options
./install.sh --uninstall --yes        # Fast VM reset to macOS defaults (restores Core shortcuts & removes Core.app/VPN.app; keeps Brew packages; add --purge-brew to remove them)
bash apps/build-app.sh Core --release  # Build Core.app (with CoreHIDGuard) into apps/Core/build/Core.app
bash apps/build-app.sh VPN --release   # Build VPN.app into apps/VPN/build/VPN.app
bash apps/build-app.sh Files --release # Build Files.app into apps/Files/build/Files.app
bash apps/build-app.sh Editor --release # Build Editor.app into apps/Editor/build/Editor.app
bash apps/build-app.sh CommandCenter --release # Build CommandCenter.app into apps/CommandCenter/build/CommandCenter.app
(cd apps/Core && swift test)           # Run Core Swift package tests
(cd apps/VPN && swift test)            # Run VPN Swift package tests
(cd apps/Files && swift test)          # Run Files Swift package tests
(cd apps/Editor && swift test)         # Run Editor Swift package tests
(cd apps/CommandCenter && swift test)  # Run CommandCenter Swift package tests
```

## Done means
- `bash tests/run-all.sh` passes with exit `0` after the final edit (keep Python 3.9 compatibility for `/usr/bin/python3` and Bash 3.2 compatibility for `/bin/bash`).
- Every claim cites verified repo-relative `path:line` anchors and observed command output.

## Never
- Never commit secrets, API keys, tokens, passwords, private keys, or real LAN IPs into tracked files (`git/local`, `git/allowed_signers`, `zsh/conf.d/local.zsh`).
- Never mutate real `~`, `/Applications`, or live macOS `defaults` inside fixture tests.
- Never run `git push` without an explicit user request.
