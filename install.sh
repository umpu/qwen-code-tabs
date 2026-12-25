#!/usr/bin/env bash
# install.sh — installs `cowork`: tmux tabs for terminal agent CLIs.
#
#   ./install.sh              install into ~/.local and hook ~/.tmux.conf
#   PREFIX=/somewhere ./install.sh
#
# Uninstall: remove ~/.local/lib/cowork, ~/.local/bin/cowork and the
# cowork-tabs block from ~/.tmux.conf.
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB_DIR="$PREFIX/lib/cowork"
BIN_DIR="$PREFIX/bin"
TMUX_CONF="$HOME/.tmux.conf"
BEGIN_MARK="# >>> cowork-tabs >>>"
END_MARK="# <<< cowork-tabs <<<"

command -v tmux >/dev/null 2>&1 || echo "warning: tmux not found — install it first (brew install tmux)"
# The sidebar and the launcher need list-panes -s, the @-prefixed pane options
# and window_activity: tmux 3.2 is the oldest release with all three.
if command -v tmux >/dev/null 2>&1; then
  tv=$(tmux -V 2>/dev/null | awk '{print $2}')
  case $tv in
    '' | 3.[2-9]* | 3.[1-9][0-9]* | [4-9].*) ;;
    *) echo "warning: tmux $tv is older than 3.2 — update it: brew install tmux" ;;
  esac
fi

mkdir -p "$LIB_DIR" "$BIN_DIR"
install -m 0755 "$SRC/lib/cowork-tabs" "$LIB_DIR/cowork-tabs"
install -m 0755 "$SRC/lib/cowork-sidebar" "$LIB_DIR/cowork-sidebar"
install -m 0755 "$SRC/lib/cowork-pane" "$LIB_DIR/cowork-pane"
install -m 0755 "$SRC/bin/cowork" "$BIN_DIR/cowork"
install -m 0644 "$SRC/tmux/cowork-tabs.conf" "$LIB_DIR/cowork-tabs.conf"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cowork-tabs"
CONFIG_FILE="$CONFIG_DIR/config"
mkdir -p "$CONFIG_DIR"
if [ -f "$CONFIG_FILE" ]; then
  echo "config kept: $CONFIG_FILE"
else
  cat >"$CONFIG_FILE" <<'CFG'
# cowork-tabs configuration. Sourced by the `cowork` command as plain shell.
# Environment variables win over this file.

# Agent CLI to run: qwen is the Qwen Code CLI (default).
COWORK_CLI="${COWORK_CLI:-qwen}"

# Arguments that resume the previous session; first launch only.
# Set to an empty string if your CLI has no resume flag.
if [ -z "${COWORK_START_ARGS+x}" ]; then COWORK_START_ARGS="--continue"; fi

# tmux session name and sidebar width in columns.
# COWORK_TABS_SESSION="${COWORK_TABS_SESSION:-cowork}"
# COWORK_TABS_SIDEBAR_WIDTH="${COWORK_TABS_SIDEBAR_WIDTH:-21}"
# COWORK_TABS_IDLE="${COWORK_TABS_IDLE:-5}"

# Other CLIs, one line at a time:
#   COWORK_CLI="${COWORK_CLI:-claude}"
#   COWORK_CLI="${COWORK_CLI:-codex}"
#   COWORK_CLI="${COWORK_CLI:-b24-cowork-code-cli}"
CFG
  echo "config created: $CONFIG_FILE"
fi

touch "$TMUX_CONF"
if grep -qF "$BEGIN_MARK" "$TMUX_CONF"; then
  echo "tmux config already includes cowork-tabs"
else
  # Keep the file the user had before the block is appended to it.
  if [ -s "$TMUX_CONF" ]; then
    cp "$TMUX_CONF" "$TMUX_CONF.bak.$(date +%Y%m%d%H%M%S)" 2>/dev/null || true
  fi
  {
    echo ""
    echo "$BEGIN_MARK"
    echo "source-file \"$LIB_DIR/cowork-tabs.conf\""
    echo "$END_MARK"
  } >>"$TMUX_CONF"
  echo "tmux config updated: $TMUX_CONF"
fi
tmux source-file "$TMUX_CONF" >/dev/null 2>&1 || true

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "add this to your shell rc: export PATH=\"$BIN_DIR:\$PATH\"" ;;
esac

echo "installed to $LIB_DIR"
echo "start with: cowork"
