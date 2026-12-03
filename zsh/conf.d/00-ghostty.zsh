# Reload Ghostty shell integration (sudo TERMINFO wrapper, OSC 133, title)
# in shells not directly spawned by Ghostty (cls, dots-sync, exec zsh, tmux).
# Ghostty's script is a no-op when already initialized in the current shell.
if [[ -n "${GHOSTTY_RESOURCES_DIR:-}" && -r "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration" ]]; then
  source "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration"
fi
