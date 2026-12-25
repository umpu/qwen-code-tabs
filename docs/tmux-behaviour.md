# tmux behaviour the keys depend on

Recorded after `Ctrl+t` opened tabs in `$HOME` and added a second session list
to the current tab, and after `Ctrl+w` closed a tab with a live agent. Each item
below is a guard in the code, not a workaround for one machine — all four were
reproduced on tmux 3.7c.

1. **A `run-shell` job expands formats in its own context.** Both
   `-c "#{pane_current_path}"` and the ids printed by
   `new-window -P -F '#{window_id} #{pane_id}'` came back as the server's
   directory and the client's pane, never the caller's tab. So a tab made with
   `Ctrl+t` was born in `$HOME`, and the split aimed at the caller's pane.
   The binding now passes `#{window_id}` as an argument (tmux expands it when
   the key is pressed), and `new_tab` finds the new window by comparing the
   window list before and after `new-window`.

2. **`split-window -t ''` does not fail.** It splits whichever pane holds the
   focus, so an empty or wrong id put a second session list into the tab on
   screen. The split now always names a pane of the window just created.

3. **`new-window -t =SESSION` places the tab after the session's *current*
   window.** With two clients attached that pointer lags behind what the
   clients show, and tmux fails with `create window failed: index N in use`:
   `Ctrl+t` created nothing at all. The code targets the last index explicitly
   (`new-window -a -t =SESSION:<last>`).

4. **`select-pane -d` does not stop a click.** tmux selects the pane under the
   mouse whatever its input state, and the key bindings then act from the
   context of the session list. The list hands the focus back to its agent on
   the next tick, and `Ctrl+w` checks `#{@qwen_code_tabs_sidebar}` before it
   closes anything.

The directory a tab opens in comes from that tab's *agent* pane
(`window_agent_dir`), never from the focused pane: the list's own directory is
where the list was started.
