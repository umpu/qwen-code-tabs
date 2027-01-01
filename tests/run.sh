#!/usr/bin/env bash
# tests/run.sh — end-to-end checks for qwen-code-tabs-sidebar and qwen-code-tabs.
# Runs against a private tmux server; the user's sessions are never touched.
set -u

DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$DIR/.." && pwd)
. "$DIR/helpers.sh"

if ! command -v tmux >/dev/null 2>&1; then
  echo "FAIL setup: tmux not found"
  exit 1
fi
if ! setup_private_server; then
  echo "FAIL setup: could not start a private tmux server on $SOCK"
  exit 1
fi

# 1. Syntax of every library and bin script.
test_syntax() {
  local f err
  for f in "$ROOT"/lib/* "$ROOT"/bin/*; do
    [ -f "$f" ] || continue
    if ! err=$(bash -n "$f" 2>&1); then
      REASON="bash -n $f: $(printf '%s' "$err" | head -1)"
      return 1
    fi
  done
  return 0
}

# 2. A static sidebar prints nothing for 6s (pane 21x54, <= 20 bytes allowed).
test_static_silent() {
  local s="${PREFIX}-static" dir="$HOME_T/proj-a" pane cap dims size
  new_tab_session "$s" "$dir" 0 sleep 600 || { REASON="could not create test session"; return 1; }
  pane=$NEW_SIDEBAR
  if ! wait_pane_text "$pane" "Sessions" 100; then
    REASON="sidebar did not paint an initial frame within 10s"
    return 1
  fi
  dims=$(tm display-message -p -t "$pane" '#{pane_width}x#{pane_height}' 2>/dev/null)
  if [ "$dims" != "21x54" ]; then
    REASON="sidebar pane is '${dims:-?}', expected 21x54"
    return 1
  fi
  if [ "$(pane_dead_flag "$pane")" = "1" ]; then
    REASON="sidebar exited before the static capture"
    return 1
  fi
  sleep 1
  cap="$WORK/static.cap"
  start_capture "$pane" "$cap"
  sleep 6
  stop_capture "$pane"
  size=$(file_size "$cap")
  if [ "$(pane_dead_flag "$pane")" = "1" ]; then
    REASON="sidebar exited during the 6s capture"
    return 1
  fi
  if [ "$size" -gt 20 ]; then
    REASON="captured $size bytes in 6s of static state (expected <= 20)"
    return 1
  fi
  return 0
}

# 3. Startup output has no full-screen clear (ESC[2J).
test_startup_no_clear() {
  local s="${PREFIX}-startup" dir="$HOME_T/proj-a" pane cap raw size clear
  new_tab_session "$s" "$dir" 2 sleep 600 || { REASON="could not create test session"; return 1; }
  pane=$NEW_SIDEBAR
  cap="$WORK/startup.cap"
  start_capture "$pane" "$cap"
  if ! wait_pane_text "$pane" "Sessions" 100; then
    stop_capture "$pane"
    REASON="sidebar did not paint a startup frame within 10s"
    return 1
  fi
  sleep 0.3
  stop_capture "$pane"
  raw=$(cat "$cap")
  size=$(file_size "$cap")
  if [ "$size" -eq 0 ]; then
    REASON="captured no startup output from sidebar"
    return 1
  fi
  clear=$(printf '\033[2J')
  if contains "$raw" "$clear"; then
    REASON="startup output contains ESC[2J (full-screen clear)"
    return 1
  fi
  return 0
}

# 4. The frame carries the header, key hints, a window row, a path row and
#    highlights the active tab with SGR reverse video.
test_frame_content() {
  local s="${PREFIX}-frame" dir="$HOME_T/proj-a" pane cap raw txt inv
  new_tab_session "$s" "$dir" 2 sleep 600 || { REASON="could not create test session"; return 1; }
  pane=$NEW_SIDEBAR
  cap="$WORK/frame.cap"
  start_capture "$pane" "$cap"
  if ! wait_pane_text "$pane" "Sessions" 100; then
    stop_capture "$pane"
    REASON="sidebar did not paint a frame within 10s"
    return 1
  fi
  sleep 0.3
  stop_capture "$pane"
  raw=$(cat "$cap")
  txt=$(strip_ansi "$raw")
  local needle
  for needle in "Sessions" "Alt+1..9" "Ctrl+t" "Ctrl+w"; do
    if ! contains "$txt" "$needle"; then
      REASON="frame lacks '$needle'"
      return 1
    fi
  done
  if ! contains "$txt" "1 proj-a"; then
    REASON="frame lacks window row '1 proj-a'"
    return 1
  fi
  if ! contains "$txt" "~/proj-a"; then
    REASON="frame lacks path row '~/proj-a'"
    return 1
  fi
  inv=$(printf '\033[7m')
  if ! contains "$raw" "${inv} 1 proj-a"; then
    REASON="active tab row is not highlighted with ESC[7m before ' 1 proj-a'"
    return 1
  fi
  return 0
}

# 5. The sidebar pulls its width back to 21 after a resize to 30 columns.
test_width_restore() {
  local s="${PREFIX}-width" dir="$HOME_T/proj-a" sidebar w0 w1 i
  new_tab_session "$s" "$dir" 0 sleep 600 || { REASON="could not create test session"; return 1; }
  sidebar=$NEW_SIDEBAR
  sleep 1.5
  w0=$(pane_width "$sidebar")
  if [ "$w0" != "21" ]; then
    REASON="initial sidebar width is '${w0:-?}', expected 21"
    return 1
  fi
  tm resize-pane -t "$sidebar" -x 30 2>/dev/null || true
  # Wait up to 2s for the sidebar to pull itself back to 21 columns.
  w1=''
  i=0
  while [ "$i" -lt 20 ]; do
    w1=$(pane_width "$sidebar")
    [ "$w1" = "21" ] && break
    sleep 0.1
    i=$((i + 1))
  done
  if [ "$w1" != "21" ]; then
    if [ "$(pane_dead_flag "$sidebar")" = "1" ]; then
      REASON="sidebar exited before restoring its width (width=$w1)"
    else
      REASON="after resize -x 30 and 2s the sidebar width is '${w1:-?}', expected 21"
    fi
    return 1
  fi
  return 0
}

# 6. Switching the active window makes that window's sidebar redraw with the
#    active-tab marker moved to the newly selected window.
test_window_switch_redraw() {
  local s="${PREFIX}-switch" dir1="$HOME_T/proj-a" dir2="$HOME_T/proj-b"
  local win1 win2 sidebar2 idx1 idx2 cap raw size inv
  new_tab_session "$s" "$dir1" 0 sleep 600 || { REASON="could not create first window"; return 1; }
  win1=$NEW_WINDOW
  add_tab_window "$s" "$dir2" 0 sleep 600 || { REASON="could not create second window"; return 1; }
  win2=$NEW_WINDOW
  sidebar2=$NEW_SIDEBAR
  tm select-window -t "$win1" 2>/dev/null || true
  sleep 2
  if [ "$(window_active "$s" "$win1")" != "1" ] || [ "$(window_active "$s" "$win2")" != "0" ]; then
    REASON="setup: window 1 is not the active one before switching"
    return 1
  fi
  idx1=$(window_index "$s" "$win1")
  idx2=$(window_index "$s" "$win2")
  cap="$WORK/switch.cap"
  start_capture "$sidebar2" "$cap"
  tm select-window -t "$win2" 2>/dev/null || true
  if ! wait_pane_text "$sidebar2" "proj-b" 30; then
    stop_capture "$sidebar2"
    REASON="sidebar of the newly active tab did not redraw within 3s"
    return 1
  fi
  sleep 0.2
  stop_capture "$sidebar2"
  size=$(file_size "$cap")
  raw=$(cat "$cap")
  if [ "$size" -eq 0 ]; then
    REASON="no output from the sidebar after select-window to the second tab"
    return 1
  fi
  inv=$(printf '\033[7m')
  if ! contains "$raw" "${inv} ${idx2} proj-b"; then
    REASON="new frame does not mark tab ${idx2} proj-b active (no ESC[7m before it); bytes=$size"
    return 1
  fi
  if contains "$raw" "${inv} ${idx1} proj-a"; then
    REASON="tab ${idx1} proj-a is still highlighted after switching to tab ${idx2}"
    return 1
  fi
  return 0
}

# 7. The sidebar of an invisible window writes nothing for 5s.
test_hidden_sidebar_silent() {
  local s="${PREFIX}-hidden" dir1="$HOME_T/proj-a" dir2="$HOME_T/proj-b"
  local win1 win2 sidebar2 cap size
  new_tab_session "$s" "$dir1" 0 sleep 600 || { REASON="could not create first window"; return 1; }
  win1=$NEW_WINDOW
  # Sidebar starts after 1s, so the capture sees its very first tick.
  add_tab_window "$s" "$dir2" 1 sleep 600 || { REASON="could not create second window"; return 1; }
  win2=$NEW_WINDOW
  sidebar2=$NEW_SIDEBAR
  tm select-window -t "$win1" 2>/dev/null || true
  if [ "$(window_active "$s" "$win1")" != "1" ] || [ "$(window_active "$s" "$win2")" != "0" ]; then
    REASON="setup: window 1 is not active / window 2 is not hidden"
    return 1
  fi
  cap="$WORK/hidden.cap"
  start_capture "$sidebar2" "$cap"
  sleep 5
  stop_capture "$sidebar2"
  size=$(file_size "$cap")
  if [ "$(pane_dead_flag "$sidebar2")" = "1" ]; then
    REASON="hidden sidebar pane exited during the 5s capture"
    return 1
  fi
  if [ "$size" -ne 0 ]; then
    REASON="hidden sidebar printed $size bytes in 5s (expected 0)"
    return 1
  fi
  return 0
}

# 8. A dead agent pane (sleep 1 with remain-on-exit) gets the ✖ mark on its row.
test_dead_pane_mark() {
  local s="${PREFIX}-dead" dir="$HOME_T/proj-a" agent sidebar cap raw txt size
  local dead i
  # The sidebar starts after 2s, so the capture is attached before its first tick.
  new_tab_session "$s" "$dir" 2 sleep 1 || { REASON="could not create test session"; return 1; }
  agent=$NEW_AGENT
  sidebar=$NEW_SIDEBAR
  cap="$WORK/dead.cap"
  start_capture "$sidebar" "$cap"
  dead=0
  i=0
  while [ "$i" -lt 25 ]; do
    dead=$(pane_dead_flag "$agent")
    [ "$dead" = "1" ] && break
    sleep 0.2
    i=$((i + 1))
  done
  if [ "$dead" != "1" ]; then
    stop_capture "$sidebar"
    REASON="agent pane ('sleep 1', remain-on-exit on) did not become dead"
    return 1
  fi
  if ! wait_pane_text "$sidebar" "✖ 1 proj-a" 50; then
    stop_capture "$sidebar"
    REASON="sidebar did not show the dead mark on the tab row within 5s"
    return 1
  fi
  sleep 0.2
  stop_capture "$sidebar"
  raw=$(cat "$cap")
  txt=$(strip_ansi "$raw")
  size=$(file_size "$cap")
  if [ "$(pane_dead_flag "$sidebar")" = "1" ]; then
    REASON="sidebar pane exited while waiting for the dead mark"
    return 1
  fi
  # The legend also contains ✖, so check the tab row itself.
  if ! contains "$txt" "✖ 1 proj-a"; then
    REASON="sidebar output has no dead mark on the tab row ('✖ 1 proj-a'); bytes=$size"
    return 1
  fi
  return 0
}

# 9. lib/qwen-code-tabs new in an isolated environment (temp HOME/XDG, private tmux
#    server): one window, two panes, left pane 21 cols tagged @qwen_code_tabs_sidebar=1,
#    window option remain-on-exit=on.
test_launcher_new() {
  local s="${PREFIX}-launch"
  local lhome="$WORK/launch-home" lxdg="$WORK/launch-xdg" ldir="$WORK/launch-home/proj-launch"
  local rcfile="$WORK/launch.rc" outfile="$WORK/launch.out" lscript="$WORK/launch.sh"
  local rc out win count panes leftpane left w tag id roe i runner_win
  mkdir -p "$ldir" "$lxdg"
  register_session "$s"
  cat > "$lscript" <<EOF
#!/bin/sh
env HOME='$lhome' XDG_CONFIG_HOME='$lxdg' QWEN_CODE_TABS_SESSION='$s' QWEN_CODE_TABS_CLI=/bin/cat QWEN_CODE_TABS_DETACH=1 '$LAUNCHER' new '$ldir' >'$outfile' 2>&1
echo \$? >'$rcfile'
EOF
  runner_win=$(tm new-window -d -P -F '#{window_id}' -t "=${PREFIX}-keepalive" \
    -n launch-runner -- sh "$lscript" 2>/dev/null)
  if [ -z "$runner_win" ]; then
    REASON="could not start the isolated runner pane in the private tmux server"
    return 1
  fi
  i=0
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if [ ! -f "$rcfile" ]; then
    REASON="qwen-code-tabs new did not finish within 8s"
    return 1
  fi
  rc=$(cat "$rcfile")
  out=$(cat "$outfile" 2>/dev/null)
  if [ "$rc" != "0" ]; then
    REASON="qwen-code-tabs new exited $rc: $(printf '%s' "$out" | head -1)"
    return 1
  fi
  if ! tm has-session -t "=$s" 2>/dev/null; then
    REASON="qwen-code-tabs new did not create session '$s' (output: $(printf '%s' "$out" | head -1))"
    return 1
  fi
  count=$(tm list-windows -t "=$s" 2>/dev/null | wc -l | tr -d ' ')
  if [ "$count" != "1" ]; then
    REASON="expected 1 window in '$s', got ${count:-0}"
    return 1
  fi
  win=$(tm list-windows -t "=$s" -F '#{window_id}' 2>/dev/null | head -1)
  panes=$(tm list-panes -t "$win" -F '#{pane_left}|#{pane_width}|#{@qwen_code_tabs_sidebar}|#{pane_id}' 2>/dev/null)
  count=$(printf '%s\n' "$panes" | wc -l | tr -d ' ')
  if [ "$count" != "2" ]; then
    REASON="expected 2 panes in the new window, got ${count:-0}"
    return 1
  fi
  leftpane=$(printf '%s\n' "$panes" | sort -t'|' -k1,1n | head -1)
  IFS='|' read -r left w tag id <<< "$leftpane"
  if [ "$left" != "0" ]; then
    REASON="leftmost pane starts at column '$left', expected 0"
    return 1
  fi
  if [ "$w" != "21" ]; then
    REASON="left pane width is '$w', expected 21"
    return 1
  fi
  if [ "$tag" != "1" ]; then
    REASON="left pane @qwen_code_tabs_sidebar is '$tag', expected 1"
    return 1
  fi
  roe=$(tm show-options -wv -t "$win" remain-on-exit 2>/dev/null)
  if [ "$roe" != "on" ]; then
    REASON="window remain-on-exit is '$roe', expected on"
    return 1
  fi
  return 0
}

# 10. The wait mark: a tab that printed while you were looking at another tab,
#     and has been quiet for QWEN_CODE_TABS_IDLE seconds, shows ●; switching to that
#     tab clears the mark. This is the only stateful part of the list.
test_wait_mark() {
  local s="${PREFIX}-mark" dir="$HOME_T/proj-a" sidebar1 agent2
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  sidebar1=$NEW_SIDEBAR
  add_tab_window "$s" "$dir" 0 /bin/sh || { REASON="could not add a second tab"; return 1; }
  agent2=$NEW_AGENT
  tm select-window -t "$s:1" 2>/dev/null || { REASON="could not select the first tab"; return 1; }
  sleep 2
  tm send-keys -t "$agent2" 'echo ready' Enter 2>/dev/null
  if ! wait_pane_text "$sidebar1" "● 2 " 90; then
    REASON="no ● on the tab that printed while another tab was visible (waited 9s)"
    return 1
  fi
  tm select-window -t "$s:2" 2>/dev/null
  sleep 1
  tm select-window -t "$s:1" 2>/dev/null
  sleep 2
  if tm capture-pane -p -t "$sidebar1" 2>/dev/null | grep -qF -- "● 2 "; then
    REASON="the ● mark is still shown after switching to that tab"
    return 1
  fi
  return 0
}

# 11. The shipped tmux config binds the keys the README documents: Alt+1..9,
#     Ctrl+t, Ctrl+w, the pane arrows. A typo here would silently take a
#     key away from the user.
test_key_bindings() {
  local conf="$ROOT/tmux/qwen-code-tabs.conf" have prefix_have want missing=''
  [ -f "$conf" ] || { REASON="tmux/qwen-code-tabs.conf is missing"; return 1; }
  if ! tm source-file "$conf" >/dev/null 2>&1; then
    REASON="could not source tmux/qwen-code-tabs.conf into the test server"
    return 1
  fi
  have=$(tm list-keys -T root 2>/dev/null | awk '{print $4}')
  for want in M-1 M-2 M-9 C-t C-w M-Left M-Right M-Up M-Down; do
    printf '%s\n' "$have" | grep -qxF -- "$want" || missing="$missing $want"
  done
  if [ -n "$missing" ]; then
    REASON="root table has no binding for:$missing"
    return 1
  fi
  prefix_have=$(tm list-keys -T prefix 2>/dev/null | awk '{print $4}')
  missing=''
  for want in '|' '-'; do
    printf '%s\n' "$prefix_have" | grep -qxF -- "$want" || missing="$missing $want"
  done
  if [ -n "$missing" ]; then
    REASON="prefix table has no split binding for:$missing"
    return 1
  fi
  return 0
}

# 12. install.sh into an isolated PREFIX/HOME: the files land with the right
#     permissions, the config and the tmux block are created, and a second run
#     does not duplicate the block. A fake tmux keeps the run away from every
#     server: install.sh only calls `tmux source-file` there.
test_install() {
  local sh="$ROOT/install.sh" ihome="$WORK/ihome" iprefix="$WORK/iprefix"
  local ixdg="$WORK/ixdg" bin="$WORK/ibin" conf out n
  mkdir -p "$ihome" "$ixdg" "$bin"
  printf '#!/bin/sh\nexit 0\n' >"$bin/tmux"
  chmod +x "$bin/tmux"
  conf="$ihome/.tmux.conf"
  # A tmux.conf the user already had: it must survive, and be backed up.
  printf '%s\n' '# my own settings' 'set -g history-limit 1000' >"$conf"

  if ! out=$(HOME="$ihome" XDG_CONFIG_HOME="$ixdg" PREFIX="$iprefix" PATH="$bin:$PATH" \
      bash "$sh" 2>&1); then
    REASON="install.sh failed: $(printf '%s' "$out" | tail -2 | tr '\n' ' ')"
    return 1
  fi

  for n in lib/qwen-code-tabs/qwen-code-tabs lib/qwen-code-tabs/qwen-code-tabs-sidebar lib/qwen-code-tabs/qwen-code-tabs-pane lib/qwen-code-tabs/qwen-code-tabs.conf bin/qwen-code-tabs; do
    if [ ! -f "$iprefix/$n" ]; then
      REASON="install.sh did not create $n"
      return 1
    fi
  done
  for n in lib/qwen-code-tabs/qwen-code-tabs lib/qwen-code-tabs/qwen-code-tabs-sidebar lib/qwen-code-tabs/qwen-code-tabs-pane bin/qwen-code-tabs; do
    [ -x "$iprefix/$n" ] || { REASON="$n is not executable"; return 1; }
  done
  [ -f "$ixdg/qwen-code-tabs/config" ] || { REASON="the config file was not created"; return 1; }
  [ -f "$conf" ] || { REASON="~/.tmux.conf was not created"; return 1; }
  if [ "$(grep -c '>>> qwen-code-tabs >>>' "$conf")" != "1" ]; then
    REASON="the tmux.conf block was not added exactly once"
    return 1
  fi
  grep -qF "source-file \"$iprefix/lib/qwen-code-tabs/qwen-code-tabs.conf\"" "$conf" || {
    REASON="the tmux.conf block does not source the installed conf"
    return 1
  }
  grep -qF '# my own settings' "$conf" || {
    REASON="install.sh lost what the user already had in ~/.tmux.conf"
    return 1
  }
  bak=$(ls "$conf".bak.* 2>/dev/null | head -1)
  if [ -z "$bak" ]; then
    REASON="install.sh did not back up ~/.tmux.conf before editing it"
    return 1
  fi
  if ! grep -qF '# my own settings' "$bak"; then
    REASON="the tmux.conf backup does not hold the original content"
    return 1
  fi

  # Second run: keeps everything and does not duplicate the block.
  if ! HOME="$ihome" XDG_CONFIG_HOME="$ixdg" PREFIX="$iprefix" PATH="$bin:$PATH" \
      bash "$sh" >/dev/null 2>&1; then
    REASON="the second install.sh run failed"
    return 1
  fi
  if [ "$(grep -c '>>> qwen-code-tabs >>>' "$conf")" != "1" ]; then
    REASON="the second run duplicated the tmux.conf block"
    return 1
  fi
  return 0
}

# 13. qwen-code-tabs reload restarts every session list in place: the list pids change,
#     both tabs keep their marked pane, and the transcript pane is untouched.
test_reload() {
  local s="${PREFIX}-reload" dir="$HOME_T/proj-a" before after n rcfile rscript runner i
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  add_tab_window "$s" "$dir" 0 /bin/sh || { REASON="could not add a second tab"; return 1; }
  before=$(tm list-panes -s -t "$s" -F '#{@qwen_code_tabs_sidebar} #{pane_pid}' | awk '$1=="1"{print $2}' | sort)
  rcfile="$WORK/reload.rc"
  rscript="$WORK/reload.sh"
  cat >"$rscript" <<EOF
#!/bin/sh
env QWEN_CODE_TABS_SESSION='$s' '$LAUNCHER' reload >/dev/null 2>&1
echo \$? >'$rcfile'
EOF
  runner=$(tm new-window -d -P -F '#{window_id}' -t "=${PREFIX}-keepalive" -n reload-runner -- sh "$rscript" 2>/dev/null)
  if [ -z "$runner" ]; then
    REASON="could not start the reload runner in the private tmux server"
    return 1
  fi
  i=0
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if [ "$(cat "$rcfile" 2>/dev/null)" != "0" ]; then
    REASON="qwen-code-tabs reload exited non-zero"
    return 1
  fi
  sleep 1
  after=$(tm list-panes -s -t "$s" -F '#{@qwen_code_tabs_sidebar} #{pane_pid}' | awk '$1=="1"{print $2}' | sort)
  if [ -z "$after" ] || [ "$before" = "$after" ]; then
    REASON="the list processes were not restarted"
    return 1
  fi
  n=$(tm list-panes -s -t "$s" -F '#{@qwen_code_tabs_sidebar}' | grep -cx 1)
  if [ "$n" != "2" ]; then
    REASON="expected two tabs with a marked list after reload, got $n"
    return 1
  fi
  return 0
}

# 14. A CLI that is not on PATH: a clear error and no tab is opened.
test_cli_not_found() {
  local s="${PREFIX}-nocli"
  local lhome="$WORK/nocli-home" lxdg="$WORK/nocli-xdg" ldir="$WORK/nocli-home/proj-nocli"
  local rcfile="$WORK/nocli.rc" outfile="$WORK/nocli.out" lscript="$WORK/nocli.sh"
  local rc out i runner_win
  mkdir -p "$ldir" "$lxdg"
  register_session "$s"
  cat > "$lscript" <<EOF
#!/bin/sh
env HOME='$lhome' XDG_CONFIG_HOME='$lxdg' QWEN_CODE_TABS_SESSION='$s' QWEN_CODE_TABS_CLI=no-such-agent-cli QWEN_CODE_TABS_DETACH=1 '$LAUNCHER' new '$ldir' >'$outfile' 2>&1
echo \$? >'$rcfile'
EOF
  runner_win=$(tm new-window -d -P -F '#{window_id}' -t "=${PREFIX}-keepalive" \
    -n nocli-runner -- sh "$lscript" 2>/dev/null)
  if [ -z "$runner_win" ]; then
    REASON="could not start the isolated runner pane in the private tmux server"
    return 1
  fi
  i=0
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if [ ! -f "$rcfile" ]; then
    REASON="qwen-code-tabs new did not finish within 8s"
    return 1
  fi
  rc=$(cat "$rcfile")
  out=$(cat "$outfile" 2>/dev/null)
  if [ "$rc" = "0" ]; then
    REASON="qwen-code-tabs new exited 0 with a missing CLI"
    return 1
  fi
  case "$out" in
    *"not found: no-such-agent-cli"*) ;;
    *) REASON="the error does not name the missing CLI: $(printf '%s' "$out" | head -1)"; return 1 ;;
  esac
  if tm has-session -t "=$s" 2>/dev/null; then
    REASON="a tab was opened for a CLI that is not on PATH"
    return 1
  fi
  return 0
}

# 15. A tab you have just looked at is not flagged again for what it printed
#     while you were in it: the "seen" time is shared, not per process.
test_visit_stays_seen() {
  local s="${PREFIX}-visit" dir="$HOME_T/proj-a" sidebar1 agent2
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  sidebar1=$NEW_SIDEBAR
  add_tab_window "$s" "$dir" 0 /bin/sh || { REASON="could not add a second tab"; return 1; }
  agent2=$NEW_AGENT
  tm select-window -t "$s:1" 2>/dev/null || { REASON="could not select the first tab"; return 1; }
  sleep 2
  tm send-keys -t "$agent2" 'echo one' Enter 2>/dev/null
  if ! wait_pane_text "$sidebar1" "● 2 " 90; then
    REASON="no ● on the tab that printed in the background"
    return 1
  fi
  # Go to that tab and print in it while it is on screen.
  tm select-window -t "$s:2" 2>/dev/null
  sleep 1
  tm send-keys -t "$agent2" 'echo two' Enter 2>/dev/null
  sleep 2
  tm select-window -t "$s:1" 2>/dev/null
  sleep 2
  sleep 6
  if tm capture-pane -p -t "$sidebar1" 2>/dev/null | grep -qF -- "● 2 "; then
    REASON="the tab is flagged again after it was looked at and printed on screen"
    return 1
  fi
  return 0
}

# 16. A window pinned by resize-window is unpinned by repair: it drops the
#     manual window-size, so the tab follows the client again.
test_unpin_window() {
  local s="${PREFIX}-pin" dir="$HOME_T/proj-a" win rcfile rscript runner i
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  win=$NEW_WINDOW
  tm resize-window -t "$win" -x 60 -y 20 2>/dev/null
  if ! tm show-options -w -t "$win" 2>/dev/null | grep -q 'window-size manual'; then
    REASON="resize-window did not pin the test window"
    return 1
  fi
  rcfile="$WORK/pin.rc"
  rscript="$WORK/pin.sh"
  cat >"$rscript" <<EOF
#!/bin/sh
env QWEN_CODE_TABS_SESSION='$s' '$LAUNCHER' repair >/dev/null 2>&1
echo \$? >'$rcfile'
EOF
  runner=$(tm new-window -d -P -F '#{window_id}' -t "=${PREFIX}-keepalive" -n pin-runner -- sh "$rscript" 2>/dev/null)
  if [ -z "$runner" ]; then
    REASON="could not start the repair runner in the private tmux server"
    return 1
  fi
  i=0
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if [ ! -f "$rcfile" ]; then
    REASON="qwen-code-tabs repair did not finish within 8s"
    return 1
  fi
  if tm show-options -w -t "$win" 2>/dev/null | grep -q 'window-size manual'; then
    REASON="repair left window-size manual on the tab"
    return 1
  fi
  return 0
}

# 17. A tab whose agent only repaints itself — escape sequences, no new text —
#     counts as window activity in tmux but prints nothing to read. It must not
#     be flagged as waiting: that mark never went away, because the tab kept
#     ticking while nothing had changed on screen.
test_repaint_is_not_output() {
  local s="${PREFIX}-repaint" dir="$HOME_T/proj-a" sidebar1
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  sidebar1=$NEW_SIDEBAR
  add_tab_window "$s" "$dir" 0 /bin/sh -c 'while :; do printf "\033[0m"; sleep 1; done' ||
    { REASON="could not add a repainting tab"; return 1; }
  tm select-window -t "$s:1" 2>/dev/null || { REASON="could not select the first tab"; return 1; }
  sleep 9
  if tm capture-pane -p -t "$sidebar1" 2>/dev/null | grep -qF -- "● 2 "; then
    REASON="a tab that only repainted itself is flagged as waiting"
    return 1
  fi
  return 0
}

# 18. A tab whose own text holds a "|" must not break the list. The record the
#     sidebar reads has one line per pane, and the directory of a tab, its name
#     and the tail of its agent's screen ("Enter: Выбор | Esc | Отмена") all end
#     up in it. With "|" as the separator such a value shifted every field after
#     it: the change timestamp landed in a text column and a path in a number,
#     and the sidebar flooded its pane with shell errors or listed wrong tabs.
test_pipe_in_path() {
  local s="${PREFIX}-pipe" dir="$HOME_T/proj-a" pipedir="$HOME_T/pr|oject" sidebar1 cap
  mkdir -p "$pipedir" || { REASON="could not create a directory with '|'"; return 1; }
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  sidebar1=$NEW_SIDEBAR
  add_tab_window "$s" "$pipedir" 0 /bin/sh || { REASON="could not add a tab in 'pr|oject'"; return 1; }
  tm select-window -t "$s:1" 2>/dev/null || { REASON="could not select the first tab"; return 1; }
  sleep 5
  cap=$(tm capture-pane -p -t "$sidebar1" 2>/dev/null)
  case $cap in
    *"syntax error"*|*"operand expected"*|*"integer expression expected"*)
      REASON="the sidebar broke on a '|' in a tab's text"
      return 1
      ;;
  esac
  if ! contains "$cap" "pr|oject"; then
    REASON="the tab in 'pr|oject' is missing from the list"
    return 1
  fi
  return 0
}

# 19. Ctrl+t makes the tab in the directory of the tab it was pressed in, and
#     leaves every other tab alone. The key hands over the window, not a path:
#     the focused pane may be the session list, and a split that named the list
#     used to add a second session list to the tab the user stood in.
test_new_tab_dir() {
  local s="${PREFIX}-newdir" dir="$HOME_T/proj-a" other="$HOME_T/proj-b"
  local lhome="$WORK/newdir-home" lxdg="$WORK/newdir-xdg"
  local rcfile="$WORK/newdir.rc" outfile="$WORK/newdir.out" lscript="$WORK/newdir.sh"
  local rc out win newwin w agent got want panes i runner_win
  mkdir -p "$dir" "$other" "$lxdg"
  new_tab_session "$s" "$dir" 0 sleep 600 || { REASON="could not create test session"; return 1; }
  win=$NEW_WINDOW
  want=$(cd "$dir" && pwd -P)
  # The caller stands in another directory: the tab must follow the window.
  cat >"$lscript" <<EOF
#!/bin/sh
cd '$other' || exit 1
env HOME='$lhome' XDG_CONFIG_HOME='$lxdg' QWEN_CODE_TABS_SESSION='$s' QWEN_CODE_TABS_CLI=/bin/cat QWEN_CODE_TABS_DETACH=1 '$LAUNCHER' new --window '$win' >'$outfile' 2>&1
echo \$? >'$rcfile'
EOF
  runner_win=$(tm new-window -d -P -F '#{window_id}' -t "=${PREFIX}-keepalive" \
    -n newdir-runner -- sh "$lscript" 2>/dev/null)
  if [ -z "$runner_win" ]; then
    REASON="could not start the launcher runner in the private tmux server"
    return 1
  fi
  i=0
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if [ ! -f "$rcfile" ]; then
    REASON="qwen-code-tabs new --window did not finish within 8s"
    return 1
  fi
  rc=$(cat "$rcfile")
  out=$(cat "$outfile" 2>/dev/null)
  if [ "$rc" != "0" ]; then
    REASON="qwen-code-tabs new --window exited $rc: $(printf '%s' "$out" | head -1)"
    return 1
  fi
  newwin=''
  for w in $(tm list-windows -t "=$s" -F '#{window_id}' 2>/dev/null); do
    [ "$w" = "$win" ] || newwin=$w
  done
  if [ -z "$newwin" ]; then
    REASON="no new tab was made (output: $(printf '%s' "$out" | head -1))"
    return 1
  fi
  panes=$(tm list-panes -t "$win" -F '#{pane_id}' 2>/dev/null | wc -l | tr -d ' ')
  if [ "$panes" != "2" ]; then
    REASON="the tab the key was pressed in holds $panes panes, expected 2: a list was split into it"
    return 1
  fi
  panes=$(tm list-panes -t "$newwin" -F '#{@qwen_code_tabs_sidebar}|#{pane_width}' 2>/dev/null)
  if [ "$(printf '%s\n' "$panes" | grep -c '^1|21$')" != "1" ]; then
    REASON="the new tab has no 21-column session list: $(printf '%s' "$panes" | tr '\n' ' ')"
    return 1
  fi
  agent=$(tm list-panes -t "$newwin" -F '#{pane_id}|#{@qwen_code_tabs_sidebar}' 2>/dev/null |
    awk -F'|' '$2 != "1" {print $1; exit}')
  if [ -z "$agent" ]; then
    REASON="the new tab has no agent pane"
    return 1
  fi
  got=$(tm display-message -p -t "$agent" '#{pane_current_path}' 2>/dev/null)
  if [ "$got" != "$want" ]; then
    REASON="the new tab opened in '${got:-?}', expected '$want'"
    return 1
  fi
  return 0
}

# 20. The session list never keeps the focus. A click selects a pane whatever
#     its input state — the mouse is on — and from the list Ctrl+t read its
#     directory while Ctrl+w closed the tab with the agent in it. The list hands
#     the focus back to the agent.
test_list_gives_focus_back() {
  local s="${PREFIX}-bounce" dir="$HOME_T/proj-a" win sidebar agent i active
  new_tab_session "$s" "$dir" 0 sleep 600 || { REASON="could not create test session"; return 1; }
  win=$NEW_WINDOW
  sidebar=$NEW_SIDEBAR
  agent=$NEW_AGENT
  tm select-pane -t "$sidebar" 2>/dev/null || { REASON="could not focus the list"; return 1; }
  i=0
  while [ "$i" -lt 40 ]; do
    active=$(tm display-message -p -t "$win" '#{pane_id}' 2>/dev/null)
    if [ "$active" = "$agent" ]; then
      return 0
    fi
    sleep 0.1
    i=$((i + 1))
  done
  REASON="the list kept the focus for 4s (the tab's active pane is ${active:-?})"
  return 1
}

# 21. The tab follows the directory the agent itself works in, taken from the
#     terminal title: a CLI keeps its own cwd, `/cd` moves that one, and the
#     process stays where it started. A name is believed only when a directory
#     of that name sits next to the pane's own.
test_title_names_dir() {
  local s="${PREFIX}-title" dir="$HOME_T/proj-a" other="$HOME_T/proj-b"
  local agent sidebar win got i=0
  mkdir -p "$other"
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  agent=$NEW_AGENT
  sidebar=$NEW_SIDEBAR
  win=$NEW_WINDOW
  tm send-keys -t "$agent" 'printf "\033]2;B24 - proj-b\007"' Enter 2>/dev/null
  got=''
  while [ "$i" -lt 80 ]; do
    got=$(tm display-message -p -t "$win" '#{window_name}' 2>/dev/null)
    [ "$got" = "proj-b" ] && break
    sleep 0.1
    i=$((i + 1))
  done
  if [ "$got" != "proj-b" ]; then
    REASON="the tab is named '${got:-?}' after its title named proj-b"
    return 1
  fi
  if ! wait_pane_text "$sidebar" "proj-b" 60; then
    REASON="the list does not show the directory the title named"
    return 1
  fi
  return 0
}

# 25. The Cowork Code CLI title names its directory after ` | `:
#     `Cowork Code CLI | cowork`, and the directory sits inside the one the pane
#     started in. Both the separator and that level have to be understood.
test_cowork_title_names_dir() {
  local s="${PREFIX}-cowork-title" dir="$HOME_T/proj-a" other="$HOME_T/proj-a/cowork"
  local agent sidebar win got i=0
  mkdir -p "$other"
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  agent=$NEW_AGENT
  sidebar=$NEW_SIDEBAR
  win=$NEW_WINDOW
  tm send-keys -t "$agent" 'printf "\033]2;Cowork Code CLI | cowork\007"' Enter 2>/dev/null
  got=''
  while [ "$i" -lt 80 ]; do
    got=$(tm display-message -p -t "$win" '#{window_name}' 2>/dev/null)
    [ "$got" = "cowork" ] && break
    sleep 0.1
    i=$((i + 1))
  done
  if [ "$got" != "cowork" ]; then
    REASON="the tab is named '${got:-?}' after its title said 'Cowork Code CLI | cowork'"
    return 1
  fi
  if ! wait_pane_text "$sidebar" "cowork" 60; then
    REASON="the list does not show the directory the Cowork title named"
    return 1
  fi
  return 0
}

# 22. A busy agent is not flagged. A turn spent on subagents repaints nothing
#     for minutes, and the old rule — silence plus a changed screen — marked it
#     as waiting for you. The spinner a CLI puts in its terminal title is what
#     separates working from waiting.
test_busy_not_flagged() {
  local s="${PREFIX}-busy" dir="$HOME_T/proj-a" sidebar1 agent2
  new_tab_session "$s" "$dir" 0 /bin/sh || { REASON="could not create test session"; return 1; }
  sidebar1=$NEW_SIDEBAR
  add_tab_window "$s" "$dir" 0 /bin/sh || { REASON="could not add a second tab"; return 1; }
  agent2=$NEW_AGENT
  tm select-window -t "$s:1" 2>/dev/null || { REASON="could not select the first tab"; return 1; }
  sleep 2
  # Working: the title carries a spinner, and the screen changes.
  tm send-keys -t "$agent2" 'printf "\033]2;◐ B24 - proj-a\007"; echo working' Enter 2>/dev/null
  sleep 8
  if tm capture-pane -p -t "$sidebar1" 2>/dev/null | grep -qF -- "● 2 "; then
    REASON="a tab whose title carries a spinner was flagged as waiting"
    return 1
  fi
  # The same tab, title without the spinner: now it waits for you.
  tm send-keys -t "$agent2" 'printf "\033]2;B24 - proj-a\007"; echo done' Enter 2>/dev/null
  if ! wait_pane_text "$sidebar1" "● 2 " 90; then
    REASON="an idle tab was not flagged after its title lost the spinner"
    return 1
  fi
  return 0
}

# 23. Quitting the agent leaves a shell in the pane: the tab is a terminal
#     first, so closing the agent must not cost you the tab.
test_shell_after_agent_exit() {
  local s="${PREFIX}-exit" dir="$HOME_T/proj-a"
  local lhome="$WORK/exit-home" lxdg="$WORK/exit-xdg"
  local rcfile="$WORK/exit.rc" outfile="$WORK/exit.out" lscript="$WORK/exit.sh"
  local rc out pane cmd dead i=0
  mkdir -p "$lhome" "$lxdg"
  cat >"$lscript" <<EOF
#!/bin/sh
env HOME='$lhome' XDG_CONFIG_HOME='$lxdg' SHELL=/bin/sh \\
  QWEN_CODE_TABS_SESSION='$s' QWEN_CODE_TABS_CLI=/usr/bin/true \\
  QWEN_CODE_TABS_START_ARGS='' QWEN_CODE_TABS_DETACH=1 \\
  '$LAUNCHER' '$dir' >'$outfile' 2>&1
echo \$? >'$rcfile'
EOF
  tm new-window -d -t "=${PREFIX}-keepalive" -n exit-runner -- sh "$lscript" >/dev/null 2>&1 ||
    { REASON="could not start the launcher in the private tmux server"; return 1; }
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  [ -f "$rcfile" ] || { REASON="the launcher did not finish within 8s"; return 1; }
  register_session "$s"
  rc=$(cat "$rcfile")
  out=$(cat "$outfile" 2>/dev/null)
  if [ "$rc" != "0" ]; then
    REASON="the launcher exited $rc: $(printf '%s' "$out" | head -1)"
    return 1
  fi
  pane=$(tm list-panes -t "=$s" -F '#{pane_id}|#{@qwen_code_tabs_sidebar}' 2>/dev/null |
    awk -F'|' '$2 != "1" {print $1; exit}')
  if [ -z "$pane" ]; then
    REASON="the tab has no agent pane"
    return 1
  fi
  i=0
  cmd=''
  while [ "$i" -lt 80 ]; do
    cmd=$(tm display-message -p -t "$pane" '#{pane_current_command}' 2>/dev/null)
    # /bin/sh is bash on macOS, and it reports itself as bash.
    case $cmd in sh|bash|zsh|-sh|-zsh) break ;; esac
    sleep 0.1
    i=$((i + 1))
  done
  case $cmd in
    sh|bash|zsh|-sh|-zsh) ;;
    *)
      REASON="after the agent exited the pane runs '${cmd:-?}', expected a shell"
      return 1
      ;;
  esac
  dead=$(pane_dead_flag "$pane")
  if [ "$dead" != "0" ]; then
    REASON="the pane is dead (${dead:-?}) after the agent exited"
    return 1
  fi
  if ! tm capture-pane -p -t "$pane" 2>/dev/null | grep -qF "a shell in"; then
    REASON="the pane did not say it is a shell now"
    return 1
  fi
  return 0
}

# 24. `qwen-code-tabs shell` makes a terminal tab: a plain shell instead of the
#     CLI, with the session list beside it, in the directory of the tab it was
#     opened from.
test_shell_tab() {
  local s="${PREFIX}-shelltab" dir="$HOME_T/proj-a" other="$HOME_T/proj-b"
  local lhome="$WORK/shelltab-home" lxdg="$WORK/shelltab-xdg"
  local rcfile="$WORK/shelltab.rc" outfile="$WORK/shelltab.out" lscript="$WORK/shelltab.sh"
  local rc out win newwin w agent cmd panes i=0
  mkdir -p "$dir" "$other" "$lxdg"
  new_tab_session "$s" "$dir" 0 sleep 600 || { REASON="could not create test session"; return 1; }
  win=$NEW_WINDOW
  cat >"$lscript" <<EOF
#!/bin/sh
cd '$other' || exit 1
env HOME='$lhome' XDG_CONFIG_HOME='$lxdg' SHELL=/bin/sh QWEN_CODE_TABS_SESSION='$s' \\
  QWEN_CODE_TABS_CLI=/bin/cat QWEN_CODE_TABS_DETACH=1 \\
  '$LAUNCHER' shell --window '$win' >'$outfile' 2>&1
echo \$? >'$rcfile'
EOF
  tm new-window -d -t "=${PREFIX}-keepalive" -n shelltab-runner -- sh "$lscript" >/dev/null 2>&1 ||
    { REASON="could not start the launcher in the private tmux server"; return 1; }
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  [ -f "$rcfile" ] || { REASON="qwen-code-tabs shell did not finish within 8s"; return 1; }
  rc=$(cat "$rcfile")
  out=$(cat "$outfile" 2>/dev/null)
  if [ "$rc" != "0" ]; then
    REASON="qwen-code-tabs shell exited $rc: $(printf '%s' "$out" | head -1)"
    return 1
  fi
  newwin=''
  for w in $(tm list-windows -t "=$s" -F '#{window_id}' 2>/dev/null); do
    [ "$w" = "$win" ] || newwin=$w
  done
  if [ -z "$newwin" ]; then
    REASON="no terminal tab was made (output: $(printf '%s' "$out" | head -1))"
    return 1
  fi
  panes=$(tm list-panes -t "$newwin" -F '#{@qwen_code_tabs_sidebar}|#{pane_width}' 2>/dev/null)
  if [ "$(printf '%s\n' "$panes" | grep -c '^1|21$')" != "1" ]; then
    REASON="the terminal tab has no 21-column session list: $(printf '%s' "$panes" | tr '\n' ' ')"
    return 1
  fi
  agent=$(tm list-panes -t "$newwin" -F '#{pane_id}|#{@qwen_code_tabs_sidebar}' 2>/dev/null |
    awk -F'|' '$2 != "1" {print $1; exit}')
  if [ -z "$agent" ]; then
    REASON="the terminal tab has no shell pane"
    return 1
  fi
  cmd=''
  i=0
  while [ "$i" -lt 80 ]; do
    cmd=$(tm display-message -p -t "$agent" '#{pane_current_command}' 2>/dev/null)
    case $cmd in sh|bash|zsh|-sh|-zsh) break ;; esac
    sleep 0.1
    i=$((i + 1))
  done
  case $cmd in
    sh|bash|zsh|-sh|-zsh) ;;
    *)
      REASON="the terminal tab runs '${cmd:-?}', expected a shell (the CLI must not start)"
      return 1
      ;;
  esac
  return 0
}

# 26. The list leaves no stale frames behind: after a start, a resize down and
#     up, a reload and a trip to the background and back the visible screen
#     holds exactly one 'Sessions' block, the scrollback holds no copy of it,
#     and the pane's history is empty.
test_no_stale_frames() {
  local s="${PREFIX}-stale" dir="$HOME_T/proj-a" win1 win2 sidebar1 sidebar2
  local rcfile rscript runner i vis hist hist_tail
  new_tab_session "$s" "$dir" 0 sleep 600 || { REASON="could not create test session"; return 1; }
  win1=$NEW_WINDOW
  sidebar1=$NEW_SIDEBAR
  add_tab_window "$s" "$dir" 0 sleep 600 || { REASON="could not add a second tab"; return 1; }
  win2=$NEW_WINDOW
  sidebar2=$NEW_SIDEBAR
  tm select-window -t "$win1" 2>/dev/null || { REASON="could not select the first tab"; return 1; }
  if ! wait_pane_text "$sidebar1" "Sessions" 100; then
    REASON="sidebar did not paint an initial frame within 10s"
    return 1
  fi

  check_one_frame() { # pane label
    local pane=$1 label=$2 vis hist
    # Give the list a tick to react to whatever the scenario just did.
    sleep 1.5
    vis=$(tm capture-pane -p -t "$pane" 2>/dev/null | grep -c 'Sessions' | tr -d ' ')
    if [ "$vis" != "1" ]; then
      REASON="$label: visible screen holds $vis 'Sessions' blocks, expected 1"
      return 1
    fi
    hist=$(tm capture-pane -p -S -100 -t "$pane" 2>/dev/null | grep -c 'Sessions' | tr -d ' ')
    if [ "$hist" != "1" ]; then
      REASON="$label: capture -S -100 holds $hist 'Sessions' blocks, expected 1"
      return 1
    fi
    hist=$(tm display-message -p -t "$pane" '#{history_size}' 2>/dev/null | tr -d ' ')
    if [ "$hist" != "0" ]; then
      REASON="$label: history_size is '${hist:-?}', expected 0"
      return 1
    fi
    return 0
  }

  check_one_frame "$sidebar1" "after start" || return 1

  # Resize down, then back up: the pane is cleared and repainted once.
  tm resize-window -t "$win1" -x 60 -y 16 2>/dev/null || { REASON="could not shrink the window"; return 1; }
  check_one_frame "$sidebar1" "after shrinking the window" || return 1
  tm resize-window -t "$win1" -x 80 -y 54 2>/dev/null || { REASON="could not grow the window"; return 1; }
  check_one_frame "$sidebar1" "after growing the window" || return 1

  # Reload respawns the list pane in place: the old frame must not remain.
  rcfile="$WORK/stale-reload.rc"
  rscript="$WORK/stale-reload.sh"
  cat >"$rscript" <<EOF
#!/bin/sh
env QWEN_CODE_TABS_SESSION='$s' '$LAUNCHER' reload >/dev/null 2>&1
echo \$? >'$rcfile'
EOF
  runner=$(tm new-window -d -P -F '#{window_id}' -t "=${PREFIX}-keepalive" -n stale-runner -- sh "$rscript" 2>/dev/null)
  if [ -z "$runner" ]; then
    REASON="could not start the reload runner in the private tmux server"
    return 1
  fi
  i=0
  while [ "$i" -lt 80 ] && [ ! -f "$rcfile" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if [ "$(cat "$rcfile" 2>/dev/null)" != "0" ]; then
    REASON="qwen-code-tabs reload exited non-zero"
    return 1
  fi
  check_one_frame "$sidebar1" "after reload" || return 1

  # Away to the hidden tab and back: the visible list is reset on return.
  tm select-window -t "$win2" 2>/dev/null || { REASON="could not switch to the second tab"; return 1; }
  check_one_frame "$sidebar2" "on the second tab after switching" || return 1
  tm select-window -t "$win1" 2>/dev/null || { REASON="could not switch back to the first tab"; return 1; }
  check_one_frame "$sidebar1" "after returning to the first tab" || return 1
  return 0
}

run_test "01-bash-n-syntax" test_syntax
run_test "02-sidebar-static-silent" test_static_silent
run_test "03-startup-no-clear" test_startup_no_clear
run_test "04-frame-content" test_frame_content
run_test "05-sidebar-restores-width" test_width_restore
run_test "06-window-switch-redraw" test_window_switch_redraw
run_test "07-hidden-sidebar-silent" test_hidden_sidebar_silent
run_test "08-dead-pane-mark" test_dead_pane_mark
run_test "09-launcher-new-tab" test_launcher_new
run_test "10-wait-mark" test_wait_mark
run_test "11-key-bindings" test_key_bindings
run_test "12-install-sh" test_install
run_test "13-reload" test_reload
run_test "14-cli-not-found" test_cli_not_found
run_test "15-visit-stays-seen" test_visit_stays_seen
run_test "16-unpin-window" test_unpin_window
run_test "17-repaint-not-output" test_repaint_is_not_output
run_test "18-pipe-in-path" test_pipe_in_path
run_test "19-new-tab-dir" test_new_tab_dir
run_test "20-list-gives-focus-back" test_list_gives_focus_back
run_test "21-title-names-dir" test_title_names_dir
run_test "22-busy-not-flagged" test_busy_not_flagged
run_test "23-shell-after-agent-exit" test_shell_after_agent_exit
run_test "24-shell-tab" test_shell_tab
run_test "25-cowork-title-names-dir" test_cowork_title_names_dir
run_test "26-no-stale-frames" test_no_stale_frames

echo
printf 'summary: %d ok, %d FAIL, %d SKIP\n' "$OK" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
