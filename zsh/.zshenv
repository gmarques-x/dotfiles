# Every zsh reads this first (~/.zshenv is a link to it). Keep it quiet and fast.
export HOMEBREW_NO_ENV_HINTS=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_CLEANUP_MAX_AGE_DAYS=7
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"

# The rest of the zsh config lives in ~/.config/zsh.
export ZDOTDIR="$XDG_CONFIG_HOME/zsh"

# Keep dotfiles out of ~/ : tools that honour a variable are pointed at an XDG folder.
export SHELL_SESSIONS_DISABLE=1                            # /etc/zshrc_Apple_Terminal ignores SHELL_SESSION_DIR and writes into ZDOTDIR/.zsh_sessions
export LESSHISTFILE="$XDG_STATE_HOME/less/history"
export PYTHON_HISTORY="$XDG_STATE_HOME/python/history"
export ATUIN_HOME="$XDG_DATA_HOME/atuin"                  # history; otherwise ~/.atuin
export WGETRC="$XDG_CONFIG_HOME/wget/wgetrc"              # keeps ~/.wget-hsts out of ~/
export LG_CONFIG_FILE="$XDG_CONFIG_HOME/lazygit/config.yml,$XDG_CONFIG_HOME/lazygit/theme.yml"
export CLOUDSDK_CONFIG="$XDG_CONFIG_HOME/gcloud"

export EDITOR="${EDITOR:-nvim}" VISUAL="${VISUAL:-nvim}"
export TERMINAL="${TERMINAL:-Ghostty}"
export LANG="${LANG:-en_US.UTF-8}"

typeset -U path
path=("$HOME/.local/bin" $path)

# Unity CLI (when installed)
[[ -f "$HOME/.unity/env" ]] && source "$HOME/.unity/env"
