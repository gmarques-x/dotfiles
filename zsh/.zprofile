# Login shells: Homebrew's environment (PATH, HOMEBREW_PREFIX, ...).
if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv zsh)"
elif [[ -x /usr/local/bin/brew ]]; then
  eval "$(/usr/local/bin/brew shellenv zsh)"
fi
# /etc/zprofile (path_helper) reorders PATH after .zshenv; put ~/.local/bin back first.
typeset -U path
path=("$HOME/.local/bin" ${path:#$HOME/.local/bin})

# Hydrate ssh-agent from Apple Keychain once per login so git SSH commit signing
# doesn't prompt for a passphrase after a reboot.
if [[ "$OSTYPE" == darwin* ]] && (( $+commands[ssh-add] )) && ! ssh-add -L >/dev/null 2>&1; then
  SSH_ASKPASS_REQUIRE=never ssh-add --apple-load-keychain </dev/null >/dev/null 2>&1 || true
fi
