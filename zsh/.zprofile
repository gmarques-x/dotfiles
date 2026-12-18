# Login shells: Homebrew's environment (PATH, HOMEBREW_PREFIX, ...).
if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv zsh)"
elif [[ -x /usr/local/bin/brew ]]; then
  eval "$(/usr/local/bin/brew shellenv zsh)"
fi
# /etc/zprofile (path_helper) reorders PATH after .zshenv; put ~/.local/bin back first,
# and expose additional binary components installed via `gcloud components install`.
typeset -U path
if [[ -n "${HOMEBREW_PREFIX:-}" && -d "$HOMEBREW_PREFIX/share/google-cloud-sdk/bin" ]]; then
  path=("$HOMEBREW_PREFIX/share/google-cloud-sdk/bin" $path)
fi
path=("$HOME/.local/bin" ${path:#$HOME/.local/bin})

# Hydrate ssh-agent from Apple Keychain once per login so git SSH commit signing
<<<<<<< Updated upstream
# doesn't prompt for a passphrase after a reboot. Probe SSH_AUTH_SOCK with a
# short timeout first so a crash-looping macOS com.openssh.ssh-agent (launchd
# keeps the listener socket open) never freezes shell startup.
if [[ "$OSTYPE" == darwin* ]] && (( $+commands[ssh-add] )) && [[ -S "${SSH_AUTH_SOCK:-}" ]]; then
  () {
    emulate -L zsh
    setopt localtraps
    trap '' PIPE
    local fd _b
    if zmodload -s zsh/net/socket zsh/zselect 2>/dev/null; then
      zsocket "$SSH_AUTH_SOCK" 2>/dev/null || return 0
      fd=$REPLY
      printf '\000\000\000\001\013' >&$fd 2>/dev/null || { exec {fd}<&- 2>/dev/null; return 0; }
      if ! { zselect -t 100 -r "$fd" 2>/dev/null && IFS= read -u "$fd" -k 1 -r _b 2>/dev/null; }; then
        exec {fd}<&- 2>/dev/null
        return 0
      fi
      exec {fd}<&- 2>/dev/null
    fi
    if ! ssh-add -L >/dev/null 2>&1; then
      SSH_ASKPASS_REQUIRE=never ssh-add --apple-load-keychain </dev/null >/dev/null 2>&1 || true
    fi
  }
||||||| Stash base
# doesn't prompt for a passphrase after a reboot.
if [[ "$OSTYPE" == darwin* ]] && (( $+commands[ssh-add] )) && ! ssh-add -L >/dev/null 2>&1; then
  SSH_ASKPASS_REQUIRE=never ssh-add --apple-load-keychain </dev/null >/dev/null 2>&1 || true
=======
# doesn't prompt for a passphrase after a reboot.
# Runs in the background with a 5s watchdog: a wedged agent or Keychain dialog must
# never block the shell from starting. Skipped when there is no agent socket.
if [[ "$OSTYPE" == darwin* && -n "${SSH_AUTH_SOCK:-}" ]] && (( $+commands[ssh-add] )); then
  (
    {
      ssh-add -L >/dev/null 2>&1 \
        || SSH_ASKPASS_REQUIRE=never ssh-add --apple-load-keychain </dev/null >/dev/null 2>&1
    } &
    _pid=$!
    ( sleep 5; pkill -P "$_pid" 2>/dev/null; kill "$_pid" 2>/dev/null ) &
  ) >/dev/null 2>&1 &!
>>>>>>> Stashed changes
fi
