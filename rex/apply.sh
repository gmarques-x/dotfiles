#!/usr/bin/env bash
# Configure Rex.app (com.superlogical.rex) to match the active (or specified) dotfiles theme.
# Delegates cleanly to bin/themes-engine.py --only rex so install.sh and `themes` share one path.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON_BIN="${PYTHON_BIN:-python3}"

if [ "$#" -gt 0 ] && [ -n "${1:-}" ]; then
  exec "$PYTHON_BIN" -B "$REPO/bin/themes-engine.py" --only rex "$1"
else
  exec "$PYTHON_BIN" -B "$REPO/bin/themes-engine.py" --only rex apply
fi
