# A fastfetch summary once per new terminal window. DOTFILES_FETCHED records the
# terminal surface/TTY and is inherited by child shells in the same window so
# they stay quiet, while a new window (even if launched from a hotkey daemon
# that inherited an older DOTFILES_FETCHED) still fetches. Turn it off with
# DOTFILES_NO_FETCH=1 (e.g. in conf.d/local.zsh).
_fetch_id="${GHOSTTY_SURFACE_ID:-}:${REX_BLOCK:-}:${TTY:-1}"
if [[ -o interactive && -t 1 && "${DOTFILES_FETCHED:-}" != "$_fetch_id" && -z "$DOTFILES_NO_FETCH" ]] \
  && [[ "$TERM_PROGRAM" == (ghostty|rex|Apple_Terminal) || -n "${REX_SESSION:-}" ]] \
  && (( $+commands[fastfetch] )); then
  print
  fastfetch || true
  export DOTFILES_FETCHED="$_fetch_id"
fi
unset _fetch_id
