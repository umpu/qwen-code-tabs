#!/usr/bin/env bash
# install.sh — installs `qwen-code-tabs`: tmux tabs for terminal agent CLIs.
#
#   ./install.sh              install into ~/.local and hook ~/.tmux.conf
#   PREFIX=/somewhere ./install.sh
#
# Uninstall: remove ~/.local/lib/qwen-code-tabs, ~/.local/bin/qwen-code-tabs and the
# qwen-code-tabs block from ~/.tmux.conf.
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB_DIR="$PREFIX/lib/qwen-code-tabs"
BIN_DIR="$PREFIX/bin"
TMUX_CONF="$HOME/.tmux.conf"
BEGIN_MARK="# >>> qwen-code-tabs >>>"
END_MARK="# <<< qwen-code-tabs <<<"

command -v tmux >/dev/null 2>&1 || echo "warning: tmux not found — install it first (brew install tmux)"
# The sidebar and the launcher need list-panes -s, the @-prefixed pane options
# and window_activity: tmux 3.2 is the oldest release with all three.
if command -v tmux >/dev/null 2>&1; then
  tv=$(tmux -V 2>/dev/null | awk '{print $2}')
  major=${tv%%.*}
  minor=${tv#*.}
  minor=${minor%%[!0-9]*}
  case $major in
    ''|*[!0-9]*) echo "warning: could not read tmux version ('${tv:-unknown}')" ;;
    *)
      if [ "$major" -lt 3 ] || { [ "$major" -eq 3 ] && [ "${minor:-0}" -lt 2 ]; }; then
        echo "warning: tmux $tv is older than 3.2 — update it: brew install tmux"
      fi
      ;;
  esac
fi

mkdir -p "$LIB_DIR" "$BIN_DIR"
install -m 0755 "$SRC/lib/qwen-code-tabs" "$LIB_DIR/qwen-code-tabs"
install -m 0755 "$SRC/lib/qwen-code-tabs-sidebar" "$LIB_DIR/qwen-code-tabs-sidebar"
install -m 0755 "$SRC/lib/qwen-code-tabs-pane" "$LIB_DIR/qwen-code-tabs-pane"
install -m 0755 "$SRC/lib/qwen-code-tabs-run" "$LIB_DIR/qwen-code-tabs-run"

# The installed launcher and tmux config point at the library where it was
# actually installed (PREFIX may differ from ~/.local), and every path is
# quoted so a HOME or PREFIX with spaces still produces working bindings.
sed "s|^QWEN_CODE_TABS_LIB=.*|QWEN_CODE_TABS_LIB=\"\${QWEN_CODE_TABS_LIB:-$LIB_DIR}\"|" \
  "$SRC/bin/qwen-code-tabs" >"$BIN_DIR/qwen-code-tabs"
chmod 0755 "$BIN_DIR/qwen-code-tabs"

conf_esc=$(printf '%s' "$LIB_DIR" | sed 's/[\\&|]/\\&/g')
sed "s|\$HOME/.local/lib/qwen-code-tabs|$conf_esc|g" \
  "$SRC/tmux/qwen-code-tabs.conf" >"$LIB_DIR/qwen-code-tabs.conf"
chmod 0644 "$LIB_DIR/qwen-code-tabs.conf"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/qwen-code-tabs"
CONFIG_FILE="$CONFIG_DIR/config"
mkdir -p "$CONFIG_DIR"
if [ -f "$CONFIG_FILE" ]; then
  echo "config kept: $CONFIG_FILE"
else
  cat >"$CONFIG_FILE" <<'CFG'
# qwen-code-tabs configuration. Sourced by the `qwen-code-tabs` command as plain shell.
# Environment variables win over this file.

# Agent CLI to run: qwen is the Qwen Code CLI (default).
QWEN_CODE_TABS_CLI="${QWEN_CODE_TABS_CLI:-qwen}"

# Arguments that resume the previous session; first launch only.
# Set to an empty string if your CLI has no resume flag.
if [ -z "${QWEN_CODE_TABS_START_ARGS+x}" ]; then QWEN_CODE_TABS_START_ARGS="--continue"; fi

# tmux session name and sidebar width in columns.
# QWEN_CODE_TABS_SESSION="${QWEN_CODE_TABS_SESSION:-qwen-code-tabs}"
# QWEN_CODE_TABS_SIDEBAR_WIDTH="${QWEN_CODE_TABS_SIDEBAR_WIDTH:-21}"
# QWEN_CODE_TABS_IDLE="${QWEN_CODE_TABS_IDLE:-5}"

# Other CLIs, one line at a time:
#   QWEN_CODE_TABS_CLI="${QWEN_CODE_TABS_CLI:-claude}"
#   QWEN_CODE_TABS_CLI="${QWEN_CODE_TABS_CLI:-codex}"
#   QWEN_CODE_TABS_CLI="${QWEN_CODE_TABS_CLI:-b24-cowork-code-cli}"
CFG
  echo "config created: $CONFIG_FILE"
fi

touch "$TMUX_CONF"
if grep -qF "$BEGIN_MARK" "$TMUX_CONF"; then
  echo "tmux config already includes qwen-code-tabs"
else
  # Keep the file the user had before the block is appended to it.
  if [ -s "$TMUX_CONF" ]; then
    cp "$TMUX_CONF" "$TMUX_CONF.bak.$(date +%Y%m%d%H%M%S)" 2>/dev/null || true
  fi
  {
    echo ""
    echo "$BEGIN_MARK"
    echo "source-file \"$LIB_DIR/qwen-code-tabs.conf\""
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
echo "start with: qwen-code-tabs"
