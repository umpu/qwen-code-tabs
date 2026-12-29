# tmux behaviour the keys depend on

Recorded after `Ctrl+t` opened tabs in `$HOME` and added a second session list
to the current tab, and after `Ctrl+w` closed a tab with a live agent. Each item
below is a guard in the code, not a workaround for one machine: 1–4 were
reproduced on tmux 3.7c, 5–7 on 3.8a.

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

5. **A window option read back inside `list-panes` must be one line.** The list
   asks tmux for every pane in a single call, fields separated by a unit
   separator, one line per pane — and reads a window option back inside that
   format string (`#{@qwen_code_tabs_sig}`, the tail of the agent's screen).
   That tail ended in a newline, the option held it, and the row it was read in
   broke in two: every field after it shifted, so the number of the last change
   landed in a text column and the marks went wrong. The signature is now
   stored with newlines turned into spaces.

6. **The terminal title carries the CLI's own directory and its busy state.**
   Many CLIs keep a logical cwd apart from the process's (`/cd` moves the CLI,
   not the process) and print it in the title, with a spinner in front while
   they work. `#{pane_current_path}` and `lsof` keep naming the directory the
   process started in, so the title is the better source — and its spinner is
   the only honest "busy" signal, since a CLI waiting for the model burns no
   CPU at all. The title is never trusted blindly: a name is used only when a
   directory of that name sits next to or inside the pane's own. The CLIs
   disagree on the separator before the directory — `Qwen Code - app`,
   `Cowork Code CLI | cowork`, so the name is the last segment after ` - ` or
   ` | `.

7. **tmux asks the terminal for the alternate screen and for the mouse, and the
   terminal may ignore both.** A client attach was recorded through a pty: it
   sends `?1049h` (alternate screen) and `?1000h`/`?1002h`/`?1006h` (mouse). A
   terminal that honours them never scrolls its own buffer over a tmux screen
   and delivers the wheel to tmux. An embedded terminal that ignores them
   scrolls its own scrollback instead, and the whole tmux frame moves with it —
   no key or option in tmux can catch an event that never arrives. The shipped
   config keeps the status line off `pane_title` for a related reason: the CLI
   repaints that title on every animation frame, and the bar blinked with each
   repaint.
