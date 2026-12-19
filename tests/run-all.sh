#!/usr/bin/env bash
# Run all syntax checks and sandboxed fixture tests for dotfiles.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "==> bash -n"
bash -n \
  "$REPO/install.sh" \
  "$REPO/apps/build-app.sh" \
  "$REPO/bin/themes" \
  "$REPO/rex/apply.sh" \
  "$REPO/macos/settings.sh" \
  "$REPO/macos/reset-defaults.sh" \
  "$REPO/macos/debloat.sh" \
  "$REPO/macos/agents.sh" \
  "$REPO/tests/run-all.sh" \
  "$REPO/tests/install.test.sh"

echo "==> zsh -n"
if command -v zsh >/dev/null 2>&1; then
  zsh_files=(
    "$REPO/zsh/.zshenv"
    "$REPO/zsh/.zprofile"
    "$REPO/zsh/.zshrc"
    "$REPO/zsh/conf.d/"*.zsh
  )
  if [ -f "$REPO/zsh/theme.zsh" ]; then
    zsh_files+=("$REPO/zsh/theme.zsh")
  fi
  zsh -n "${zsh_files[@]}"
else
  echo "    (zsh not installed; skipped)"
fi

echo "==> python3 -m py_compile"
PYCACHE_TMP="$(mktemp -d)"
trap 'rm -rf "$PYCACHE_TMP"' EXIT
python3 -B - "$PYCACHE_TMP" \
  "$REPO/bin/install-tui.py" \
  "$REPO/bin/agy-statusline.py" \
  "$REPO/bin/themes-engine.py" <<'PY'
import os, py_compile, sys
tmp = sys.argv[1]
for src in sys.argv[2:]:
    cfile = os.path.join(tmp, os.path.basename(src) + "c")
    py_compile.compile(src, cfile=cfile, doraise=True)
PY

echo "==> swiftc -parse"
if command -v swiftc >/dev/null 2>&1; then
  for sf in "$REPO/macos/sidebar.swift" \
            "$REPO/macos/default-terminal.swift" \
            "$REPO/apps/Core/scripts/generate-icon.swift" \
            "$REPO/apps/VPN/scripts/generate-icon.swift" \
            "$REPO/apps/Files/scripts/generate-icon.swift" \
            "$REPO/apps/Editor/scripts/generate-icon.swift" \
            "$REPO/apps/CommandCenter/scripts/generate-icon.swift"; do
    swiftc -parse "$sf"
  done
else
  echo "    (swiftc not installed; skipped)"
fi

echo "==> shell test: install.test.sh"
bash "$REPO/tests/install.test.sh"

echo ""
echo "All dotfiles checks and tests passed."
