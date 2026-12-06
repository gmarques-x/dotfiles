#!/usr/bin/env bash
# Fixture tests for Home vs Pro profile, Brewfile defaults, Google Drive Mirror
# verification, ~/.config/git/ isolation, and Pro includeIf rules.
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'chmod -R u+w "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT

FAILS=0
fail() {
  FAILS=$((FAILS + 1))
  printf 'FAIL: %s\n' "$1" >&2
}
check_eq() {
  if [ "$1" != "$2" ]; then
    fail "$3 (got [$1], expected [$2])"
  fi
}

HOME_DIR="$ROOT/home"
CFG_DIR="$HOME_DIR/.config"
STATE_DIR="$HOME_DIR/.local/state"
mkdir -p "$HOME_DIR" "$CFG_DIR" "$STATE_DIR"

# Source install.sh helpers in library-only mode
export HOME="$HOME_DIR"
export XDG_CONFIG_HOME="$CFG_DIR"
export XDG_STATE_HOME="$STATE_DIR"
export DOTFILES="$REPO"
export DOTFILES_LIB_ONLY=1
# shellcheck source=../install.sh
. "$REPO/install.sh"

# ---- 1. Profile persistence
write_profile "home" "gdrive" "$HOME_DIR/My Drive"
PROFILE="" CLOUD_PROVIDER="" CLOUD_ROOT=""
load_saved_profile || fail "load_saved_profile failed"
check_eq "$PROFILE" "home" "profile=home"
check_eq "$CLOUD_PROVIDER" "gdrive" "cloud_provider=gdrive"
check_eq "$CLOUD_ROOT" "$HOME_DIR/My Drive" "cloud_root saved"

# ---- 2. Google Drive Mirror vs Stream stub detection
mkdir -p "$HOME_DIR/Library/CloudStorage/GoogleDrive-user@example.com/My Drive"
CLOUD_ROOT=""
if detect_gdrive_mirror >/dev/null 2>&1; then
  fail "Stream-only GoogleDrive stub must be rejected by detect_gdrive_mirror"
fi
# Even if CLOUD_ROOT points at Stream-only CloudStorage, it must be rejected
CLOUD_ROOT="$HOME_DIR/Library/CloudStorage/GoogleDrive-user@example.com/My Drive"
if detect_gdrive_mirror >/dev/null 2>&1; then
  fail "Explicit Stream-only CLOUD_ROOT must be rejected by is_real_apfs_dir"
fi
# Real local ~/My Drive directory must be accepted
CLOUD_ROOT=""
mkdir -p "$HOME_DIR/My Drive"
detected="$(detect_gdrive_mirror 2>/dev/null || true)"
check_eq "$detected" "$HOME_DIR/My Drive" "real local ~/My Drive accepted by detect_gdrive_mirror"

# ---- 3. Brewfile & Brewfile.apps profile defaults
home_defaults="$(default_selected_tokens_for_profile home)"
pro_defaults="$(default_selected_tokens_for_profile pro)"

# Obsidian and lab-vpn must be absent from both profiles
for removed in obsidian lab-vpn; do
  grep -qx "$removed" <<<"$home_defaults" && fail "home defaults must not contain $removed"
  grep -qx "$removed" <<<"$pro_defaults" && fail "pro defaults must not contain $removed"
done
grep -q '"obsidian"' "$REPO/Brewfile.apps" && fail "Brewfile.apps must not contain obsidian"
grep -q '"onedrive"' "$REPO/Brewfile.apps" || fail "Brewfile.apps must include optional onedrive cask"

# Optional apps unmarked on Home
for opt in claude claude-code chatgpt codex onedrive; do
  grep -qx "$opt" <<<"$home_defaults" && fail "home defaults should leave $opt unmarked"
done
# Standard Home apps marked on Home
for app in ghostty google-chrome mailspring microsoft-teams antigravity; do
  grep -qx "$app" <<<"$home_defaults" || fail "home defaults should mark $app"
done

# Pro unmarks google-chrome, mailspring, microsoft-teams (and excludes google-drive)
for pro_unmarked in google-chrome mailspring microsoft-teams onedrive google-drive claude codex; do
  grep -qx "$pro_unmarked" <<<"$pro_defaults" && fail "pro defaults should leave $pro_unmarked unmarked"
done
for pro_marked in ghostty visual-studio-code rectangle hyperkey; do
  grep -qx "$pro_marked" <<<"$pro_defaults" || fail "pro defaults should still mark $pro_marked"
done

# Checklist JSON for Pro excludes google-drive and unmarks Pro-unmarked apps
pro_json="$(build_checklist_items_json pro "")"
python3 -B - "$pro_json" <<'PY' || fail "pro checklist JSON assertions failed"
import json, sys
items = {it["id"]: it for it in json.loads(sys.argv[1])}
assert "obsidian" not in items
assert "google-drive" not in items
assert "onedrive" in items and items["onedrive"]["selected"] is False
for tok in ("google-chrome", "mailspring", "microsoft-teams"):
    assert tok in items and items[tok]["selected"] is False, f"{tok} should be unchecked on Pro"
assert items["ghostty"]["selected"] is True
PY

# ---- 4. Machine-local ~/.config/git/ setup (outside repo tree)
# Test migration from legacy ~/.config/git symlink -> real dir
ln -s "$REPO/git" "$CFG_DIR/git"
setup_git_config_dir
[ ! -L "$CFG_DIR/git" ] && [ -d "$CFG_DIR/git" ] || fail "~/.config/git must be a real directory, not a symlink"
[ -L "$CFG_DIR/git/config" ] && [ "$CFG_DIR/git/config" -ef "$REPO/git/config" ] || fail "~/.config/git/config must link to repo git/config"
[ -L "$CFG_DIR/git/ignore" ] && [ "$CFG_DIR/git/ignore" -ef "$REPO/git/ignore" ] || fail "~/.config/git/ignore must link to repo git/ignore"

# ---- 5. Pro dual GitHub includeIf isolation
mkdir -p "$HOME_DIR/.ssh"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIWorkKeyFake work@company.example\n' > "$HOME_DIR/.ssh/id_ed25519.pub"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPersonalKeyFake personal@home.example\n' > "$HOME_DIR/.ssh/id_ed25519_personal.pub"

write_git_identity "$CFG_DIR/git/local" "$CFG_DIR/git/allowed_signers" "Work Name" "work@company.example" "$HOME_DIR/.ssh/id_ed25519.pub"
write_pro_personal_git_setup "Personal Name" "personal@home.example" "gmarques-x" "$HOME_DIR/.ssh/id_ed25519_personal"

# Verify real git resolution in sandboxed HOME across repos!
mkdir -p \
  "$HOME_DIR/Developer/work-repo" \
  "$HOME_DIR/Developer/dotfiles" \
  "$HOME_DIR/Developer/agent-skills" \
  "$HOME_DIR/Developer/lab-vpn" \
  "$HOME_DIR/Developer/second-brain"
for d in work-repo dotfiles agent-skills lab-vpn second-brain; do
  git -C "$HOME_DIR/Developer/$d" init -q
done

# Helper: evaluate git config using sandboxed HOME + XDG_CONFIG_HOME (no system/global leak)
git_email_in() {
  GIT_CONFIG_NOSYSTEM=1 HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" \
    git -C "$1" config user.email 2>/dev/null || true
}
git_url_in() {
  GIT_CONFIG_NOSYSTEM=1 HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" \
    git -C "$1" config --get-all 'url.git@github-personal:gmarques-x/.insteadOf' 2>/dev/null || true
}

check_eq "$(git_email_in "$HOME_DIR/Developer/work-repo")" "work@company.example" "Pro: work-repo uses work email"
check_eq "$(git_email_in "$HOME_DIR/Developer/second-brain")" "work@company.example" "Pro: second-brain MUST NOT use personal includeIf"
check_eq "$(git_email_in "$HOME_DIR/Developer/dotfiles")" "personal@home.example" "Pro: dotfiles uses personal email"
check_eq "$(git_email_in "$HOME_DIR/Developer/agent-skills")" "personal@home.example" "Pro: agent-skills uses personal email"
check_eq "$(git_email_in "$HOME_DIR/Developer/lab-vpn")" "personal@home.example" "Pro: lab-vpn uses personal email"

for personal_repo in dotfiles agent-skills lab-vpn; do
  urls="$(git_url_in "$HOME_DIR/Developer/$personal_repo")"
  grep -qF "https://github.com/gmarques-x/" <<<"$urls" || fail "Pro: $personal_repo missing HTTPS insteadOf rewrite"
  grep -qF "git@github.com:gmarques-x/" <<<"$urls" || fail "Pro: $personal_repo missing SSH insteadOf rewrite"
done

# Verify SSH alias config & allowed_signers contain both work and personal signers
grep -qF "Host github-personal" "$HOME_DIR/.ssh/config.d/github-personal.conf" || fail "Pro: missing Host github-personal"
grep -qF "IdentityFile ~/.ssh/id_ed25519_personal" "$HOME_DIR/.ssh/config.d/github-personal.conf" || fail "Pro: missing personal IdentityFile"
grep -qF "work@company.example" "$CFG_DIR/git/allowed_signers" || fail "allowed_signers missing work signer"
grep -qF "personal@home.example" "$CFG_DIR/git/allowed_signers" || fail "allowed_signers missing personal signer"

# Verify machine-local files did NOT pollute $REPO/git/
[ -f "$CFG_DIR/git/local" ] && [ ! "$CFG_DIR/git/local" -ef "$REPO/git/local" ] || fail "git/local must live outside repo"
[ -f "$CFG_DIR/git/allowed_signers" ] && [ ! "$CFG_DIR/git/allowed_signers" -ef "$REPO/git/allowed_signers" ] || fail "allowed_signers must live outside repo"

# Idempotent re-run of write_pro_personal_git_setup must not duplicate allowed_signers or includeIf
write_pro_personal_git_setup "Personal Name" "personal@home.example" "gmarques-x" "$HOME_DIR/.ssh/id_ed25519_personal"
check_eq "$(grep -cF "personal@home.example" "$CFG_DIR/git/allowed_signers")" "1" "allowed_signers deduplicated on rerun"

if [ "$FAILS" -eq 0 ]; then
  echo "all profile-git tests passed"
else
  echo "$FAILS failure(s)" >&2
  exit 1
fi
