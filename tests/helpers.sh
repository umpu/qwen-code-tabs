#!/usr/bin/env bash
# helpers.sh — shared setup for tests/run.sh. Sourced, never executed directly.
# Bash 3.2 compatible (macOS /bin/bash). Everything runs on a private tmux
# socket, so the user's sessions (including "qwen-code-tabs") are never addressed.

set -u

: "${ROOT:?ROOT must be set before sourcing helpers.sh}"
SIDEBAR="$ROOT/lib/qwen-code-tabs-sidebar"
LAUNCHER="$ROOT/lib/qwen-code-tabs"

case ":$PATH:" in
  *":/opt/homebrew/bin:"*) ;;
  *) PATH="/opt/homebrew/bin:$PATH" ;;
esac
PATH="/usr/sbin:/sbin:$PATH"
export PATH

PREFIX="test-qwen-code-tabs-$$"
SOCK="/tmp/${PREFIX}.sock"
_tmpbase=${TMPDIR:-/tmp}
_tmpbase=${_tmpbase%/}
WORK=$(mktemp -d "${_tmpbase}/${PREFIX}.XXXXXX") || {
  echo "FAIL setup: mktemp failed" >&2
  exit 1
}
WORK=$(cd "$WORK" && pwd -P)
HOME_T="$WORK/home"
mkdir -p "$HOME_T/proj-a" "$HOME_T/proj-b"
export HOME="$HOME_T"

# Drop the caller's tmux/qwen-code-tabs state: tests must not see the user's session.
unset TMUX TMUX_PANE
unset QWEN_CODE_TABS_CONFIG QWEN_CODE_TABS_SESSION QWEN_CODE_TABS_SIDEBAR_WIDTH \
      QWEN_CODE_TABS_IDLE QWEN_CODE_TABS_CLI QWEN_CODE_TABS_START_ARGS QWEN_CODE_TABS_SIDEBAR_CMD \
      QWEN_CODE_TABS_DETACH QWEN_CODE_TABS_LIB
# Bare `tmux` calls point at the private socket too.
export TMUX="$SOCK,1,0"

CONF="$WORK/tmux.conf"
cat > "$CONF" <<'TMUXCONF'
set -g base-index 1
setw -g pane-base-index 1
set -g renumber-windows on
set -g status off
set -g escape-time 10
set -g default-terminal "screen-256color"
TMUXCONF

SESSIONS=()
OK=0
FAIL=0
SKIP=0
REASON=''

# tm — tmux on the private socket, with our test config on first start.
tm() { tmux -S "$SOCK" -f "$CONF" "$@"; }

register_session() { SESSIONS[${#SESSIONS[@]}]="$1"; }

cleanup() {
  local i=0
  while [ "$i" -lt "${#SESSIONS[@]}" ]; do
    tmux -S "$SOCK" kill-session -t "=${SESSIONS[$i]}" 2>/dev/null || true
    i=$((i + 1))
  done
  tmux -S "$SOCK" kill-server 2>/dev/null || true
  rm -f "$SOCK"
  rm -rf "$WORK"
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

setup_private_server() {
  tmux -S "$SOCK" kill-server 2>/dev/null || true
  rm -f "$SOCK"
  tm new-session -d -s "${PREFIX}-keepalive" -x 80 -y 24 -- sleep 600 2>/dev/null || return 1
  register_session "${PREFIX}-keepalive"
  return 0
}

# split_sidebar <session> <window-id> <dir> <delay>
# Adds the 21-column list pane on the left, marked @qwen_code_tabs_sidebar=1.
# Sets NEW_AGENT and NEW_SIDEBAR; leaves focus on the agent pane.
split_sidebar() {
  local s=$1 win=$2 dir=$3 delay=$4 agent sidebar
  agent=$(tm list-panes -t "$win" -F '#{pane_id}' | head -1)
  tm set-option -w -t "$win" remain-on-exit on >/dev/null 2>&1 || true
  sidebar=$(tm split-window -hb -P -F '#{pane_id}' -l 21 -t "$agent" -c "$dir" \
    -e "QWEN_CODE_TABS_SESSION=$s" \
    -e "QWEN_CODE_TABS_SIDEBAR_WIDTH=21" \
    -e "QWEN_CODE_TABS_IDLE=5" \
    -- sh -c "sleep $delay; exec \"\$0\" </dev/null" "$SIDEBAR") || return 1
  tm set-option -p -t "$sidebar" @qwen_code_tabs_sidebar 1
  tm select-pane -t "$agent" 2>/dev/null || true
  tm select-pane -d -t "$sidebar" 2>/dev/null || true
  NEW_AGENT=$agent
  NEW_SIDEBAR=$sidebar
  return 0
}

# new_tab_session <session> <dir> <delay> <agent command...>
# A qwen-code-tabs-like tab: agent pane on the right, sidebar pane on the left.
new_tab_session() {
  local s=$1 dir=$2 delay=$3 win
  shift 3
  win=$(tm new-session -d -P -F '#{window_id}' -s "$s" -x 80 -y 54 -c "$dir" \
    -n "$(basename "$dir")" -- "$@") || return 1
  register_session "$s"
  split_sidebar "$s" "$win" "$dir" "$delay" || return 1
  NEW_WINDOW=$win
  return 0
}

# add_tab_window <session> <dir> <delay> <agent command...>
# Adds a hidden window with the same two-pane layout. Sets NEW_WINDOW,
# NEW_AGENT and NEW_SIDEBAR.
add_tab_window() {
  local s=$1 dir=$2 delay=$3 win
  shift 3
  win=$(tm new-window -d -P -F '#{window_id}' -t "=$s" -c "$dir" \
    -n "$(basename "$dir")" -- "$@") || return 1
  split_sidebar "$s" "$win" "$dir" "$delay" || return 1
  NEW_WINDOW=$win
  return 0
}

start_capture() { # pane file
  : > "$2"
  tm pipe-pane -O -t "$1" "cat >> '$2'" 2>/dev/null || true
}

stop_capture() { # pane
  tm pipe-pane -t "$1" 2>/dev/null || true
  sleep 0.1
}

file_size() { wc -c < "$1" | tr -d ' '; }

strip_ansi() { printf '%s' "$1" | sed $'s/\033\\[[0-9;?]*[A-Za-z]//g'; }

contains() { case $1 in *"$2"*) return 0 ;; esac; return 1; }

pane_width() { tm display-message -p -t "$1" '#{pane_width}' 2>/dev/null; }
pane_dead_flag() { tm display-message -p -t "$1" '#{pane_dead}' 2>/dev/null; }

# wait_pane_text <pane> <text> [tries] — poll the rendered pane (~0.1s ticks).
wait_pane_text() {
  local pane=$1 needle=$2 tries=${3:-80} i=0
  while [ "$i" -lt "$tries" ]; do
    if tm capture-pane -p -t "$pane" 2>/dev/null | grep -qF -- "$needle"; then
      return 0
    fi
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

window_field() { # session window-id field
  tm list-windows -t "=$1" -F "#{window_id}|#{$3}" 2>/dev/null |
    awk -F'|' -v w="$2" '$1==w {print $2; exit}'
}
window_active() { window_field "$1" "$2" window_active; }
window_index() { window_field "$1" "$2" window_index; }

run_test() { # name function
  local name=$1 fn=$2 rc i before
  before=${#SESSIONS[@]}
  REASON=''
  "$fn"
  rc=$?
  i=$before
  while [ "$i" -lt "${#SESSIONS[@]}" ]; do
    tmux -S "$SOCK" kill-session -t "=${SESSIONS[$i]}" 2>/dev/null || true
    i=$((i + 1))
  done
  case $rc in
    0)
      OK=$((OK + 1))
      printf 'ok   %s\n' "$name"
      ;;
    2)
      SKIP=$((SKIP + 1))
      [ -n "$REASON" ] || REASON='skipped'
      printf 'SKIP %s: %s\n' "$name" "$REASON"
      ;;
    *)
      FAIL=$((FAIL + 1))
      [ -n "$REASON" ] || REASON="test exited with code $rc"
      printf 'FAIL %s: %s\n' "$name" "$REASON"
      ;;
  esac
}
