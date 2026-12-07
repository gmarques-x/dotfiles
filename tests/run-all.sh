#!/usr/bin/env bash
# Run all dotfiles syntax checks and unit/integration test suites.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0

run_check() {
  local label="$1"; shift
  printf '==> %s\n' "$label"
  if "$@"; then
    :
  else
    FAILS=$((FAILS + 1))
    printf 'FAIL: %s\n' "$label" >&2
  fi
}

# 1. Bash 3.2 syntax checks
bash_files=()
for f in \
  "$REPO/install.sh" \
  "$REPO/bin/dots-sync" \
  "$REPO/bin/dots-doctor" \
  "$REPO/bin/apply-app-configs" \
  "$REPO/macos/"*.sh \
  "$REPO/macos/DotsSync/"*.sh \
  "$REPO/macos/DotsBar/"*.sh \
  "$REPO/tests/"*.test.sh; do
  [ -f "$f" ] && bash_files+=("$f")
done
if [ "${#bash_files[@]}" -gt 0 ]; then
  run_check "bash -n (all bash scripts)" /bin/bash -n "${bash_files[@]}"
fi

# 2. Zsh syntax checks
if command -v zsh >/dev/null 2>&1; then
  zsh_files=()
  for f in \
    "$REPO/bin/theme" \
    "$REPO/zsh/.zshenv" \
    "$REPO/zsh/.zshrc" \
    "$REPO/zsh/.zprofile" \
    "$REPO/zsh/conf.d/"*.zsh; do
    [ -f "$f" ] && zsh_files+=("$f")
  done
  if [ "${#zsh_files[@]}" -gt 0 ]; then
    run_check "zsh -n (all zsh scripts)" zsh -n "${zsh_files[@]}"
  fi
fi

# 3. Python syntax checks (system Python 3.9 if present, plus active python3)
py_files=()
for f in "$REPO/bin/"*.py "$REPO/tests/"*.py; do
  [ -f "$f" ] && py_files+=("$f")
done
if [ "${#py_files[@]}" -gt 0 ]; then
  if [ -x /usr/bin/python3 ]; then
    run_check "/usr/bin/python3 -m py_compile" /usr/bin/python3 -B -m py_compile "${py_files[@]}"
  fi
  if command -v python3 >/dev/null 2>&1; then
    active_py="$(command -v python3)"
    if [ "$active_py" != "/usr/bin/python3" ]; then
      run_check "$active_py -m py_compile" "$active_py" -B -m py_compile "${py_files[@]}"
    fi
  fi
fi

# 4. Python test suites
PY_RUNNER="python3"
if ! command -v "$PY_RUNNER" >/dev/null 2>&1 && [ -x /usr/bin/python3 ]; then
  PY_RUNNER="/usr/bin/python3"
fi
for t in "$REPO/tests/"*.test.py; do
  [ -f "$t" ] || continue
  run_check "python test: $(basename "$t")" "$PY_RUNNER" -B "$t"
done

# 5. Shell test suites
for t in "$REPO/tests/"*.test.sh; do
  [ -f "$t" ] || continue
  run_check "shell test: $(basename "$t")" bash "$t"
done

printf '\n'
if [ "$FAILS" -eq 0 ]; then
  printf 'All dotfiles checks and tests passed.\n'
  exit 0
else
  printf '%d suite(s) failed.\n' "$FAILS" >&2
  exit 1
fi
