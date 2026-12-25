# qwen-code-tabs

Tabs and a session sidebar for **Qwen Code** in the terminal. One tmux window
per session, a live list on the left, and the last conversation resumed when you
start again.

![qwen-code-tabs: session list on the left, Qwen Code on the right](docs/screenshot.png)

## Install

```sh
git clone https://github.com/umpu/qwen-code-tabs.git
cd qwen-code-tabs
./install.sh
cowork
```

Adds the `cowork` command, a tmux block and a config file. Needs tmux 3.2+
(`brew install tmux`) and the `qwen` CLI. Safe to re-run: it keeps your tmux
config and never overwrites `~/.config/cowork-tabs/config`.

```sh
cowork            # open the directory, resuming its last session
cowork new        # new tab with a fresh session
cowork ls         # list sessions
cowork repair     # give a tab back its session list if it has none
cowork reload     # restart the session lists in place (after an update)
cowork kill       # close every tab
cowork info       # which CLI and flags are in use
```

After `git pull && ./install.sh`, the lists that are already running keep the old
code until they restart: `cowork reload` does that without touching the agent
panes or the conversation.

Every tab created by `cowork` gets both panes. A tab made some other way — by
hand with `tmux new-window`, by a wrapper that drives tmux itself, or one whose
list process died — is repaired on the next `cowork`, and immediately with
`cowork repair`.

| Key | Action |
| --- | --- |
| `Alt+1` … `Alt+9` | switch to a session tab |
| `Ctrl+t` | new tab in the current tab's directory (fresh session) |
| `Ctrl+w` | close the current tab |
| `Alt+arrows` | switch panes inside a tab, never into the list |

`Ctrl+t` and `Ctrl+w` are control characters and `Alt+1`…`Alt+9` are digits, so
both work in any keyboard layout. A letter under `Alt` does not: in a non-Latin
layout it arrives as a multi-byte character, and tmux matches only single-byte
Meta keys — that is why the letter shortcuts use `Ctrl`.

The list on the left is display only: it never takes the cursor, and nothing
typed reaches it — neither with the mouse nor with `Alt+arrows`. It also shows
what each tab is doing:

| Mark | Meaning |
| --- | --- |
| `●` yellow | the agent printed something after you last looked at it |
| `✖` red | the agent exited; the tab stays until `Ctrl+w` closes it |

A tab is flagged once its text has stopped changing for `COWORK_TABS_IDLE`
seconds (5 by default), so a working agent is not marked. Only the text on
screen counts: an agent that keeps repainting its own status line adds nothing
to read and is not flagged. The mark clears as soon as you switch to that tab.

<details>
<summary>Configuration</summary>

One file, `~/.config/cowork-tabs/config`, written in plain shell. Open it with
`cowork config`, inspect the result with `cowork info`. Environment variables
win over the file, and Qwen Code needs no changes.

| Setting | Default | Meaning |
| --- | --- | --- |
| `COWORK_CLI` | `qwen` | the agent CLI to launch |
| `COWORK_START_ARGS` | `--continue` | args that resume the last session; empty string disables resume |
| `COWORK_TABS_SESSION` | `cowork` | tmux session name |
| `COWORK_TABS_SIDEBAR_WIDTH` | `21` | width of the session list, in columns |
| `COWORK_TABS_IDLE` | `5` | seconds of silence after which a tab counts as waiting for you |
| `COWORK_TABS_DETACH` | `0` | `1` creates the session without attaching |

</details>

<details>
<summary>Other CLIs</summary>

Uncomment one line in the config file, or set it for a single run:

| CLI | `COWORK_CLI` |
| --- | --- |
| Qwen Code | `qwen` (default) |
| Claude Code | `claude` |
| Codex | `codex` |
| Bitrix24 Cowork Code CLI | `b24-cowork-code-cli` |

Resume flags differ between CLIs — set `COWORK_START_ARGS` to match, or to `""`
when there is nothing to resume:

```sh
COWORK_START_ARGS="--continue"   # qwen, claude, b24-cowork-code-cli
COWORK_START_ARGS=""             # no resume flag
```

Nothing is patched or proxied: `cowork` just runs your CLI in a tmux window next
to a session list.

A `COWORK_CLI` that is not on `PATH` is reported before any tab is opened, and
the message names the known CLIs that are installed.

</details>

<details>
<summary>How sessions work</summary>

- The first `cowork` starts a tmux session named `cowork` and resumes the most
  recent conversation in that directory.
- Every later tab (`cowork new`, `Ctrl+t`) starts fresh, so the same conversation
  never shows up twice.
- The list shows tmux windows, so it stays correct when you close a tab with
  `Ctrl+w`; a tab whose agent exited keeps its last screen with `✖` until you
  close it.
- The list and the tab name follow the directory the agent works in, so a `/cd`
  inside the CLI shows up in both.
- The list keeps its width when the terminal resizes: tmux scales panes
  proportionally, so the list pulls itself back to the configured width.

</details>

<details>
<summary>Keywords</summary>

qwen code, qwen-code, qwen-code-tabs, qwen code tabs, qwen code sidebar, qwen
code terminal tabs, qwen code extension, qwen code session manager, tmux tabs,
tmux sidebar, terminal agent tabs, claude code tabs, codex tabs, ai coding
agent, cli, macos, linux.

</details>

<details>
<summary>Performance</summary>

An idle list costs nothing, which matters because the sidebar redraws next to a
busy agent pane:

- only the visible tab draws and polls; the lists of the other tabs just sleep,
  so four tabs do not mean four pollers;
- the list compares the new frame with the previous one and returns without
  writing anything when they match;
- when the frame did change, only the rows that changed are rewritten at their
  own position — a tab switch moves the highlight on one line, not the whole
  pane — and the screen is never cleared (`ESC[2J` is not used at all);
- the expensive lookups (the `lsof` that resolves a pane's directory, the
  `capture-pane` that decides whether a tab waits for you) are cached per pid
  and skipped for a pane whose agent already exited.

Measure it yourself — with nothing changing, the list writes zero bytes:

```sh
tmux pipe-pane -O -t <sidebar-pane> 'cat >> /tmp/sidebar.out'
sleep 10
tmux pipe-pane -t <sidebar-pane>
wc -c </tmp/sidebar.out      # 0
```

</details>

<details>
<summary>Tests</summary>

```sh
./tests/run.sh
```

Thirteen checks against a private tmux socket — your own sessions are never
addressed: shell syntax, the list writes nothing while nothing changes, no
full-screen clear, the frame contents and the active-tab highlight, the width
being restored after a resize, a redraw on a tab switch, hidden tabs staying
silent, the `✖` and `●` marks, `cowork-tabs new` in an isolated `HOME`, the key
bindings the shipped tmux config defines, `install.sh` in an isolated
`PREFIX`/`HOME` (twice, to prove it stays idempotent), and `cowork reload`
restarting the running lists in place.

</details>

## License

MIT
