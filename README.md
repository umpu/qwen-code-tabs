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
qwen-code-tabs
```

Adds the `qwen-code-tabs` command, a tmux block and a config file. Needs tmux 3.2+
(`brew install tmux`) and the `qwen` CLI. Safe to re-run: it keeps your tmux
config and never overwrites `~/.config/qwen-code-tabs/config`.

```sh
qwen-code-tabs            # open the directory, resuming its last session
qwen-code-tabs new        # new tab with a fresh session
qwen-code-tabs ls         # list sessions
qwen-code-tabs repair     # give a tab back its session list if it has none
qwen-code-tabs reload     # restart the session lists in place (after an update)
qwen-code-tabs kill       # close every tab
qwen-code-tabs info       # which CLI and flags are in use
```

After `git pull && ./install.sh`, the lists that are already running keep the old
code until they restart: `qwen-code-tabs reload` does that without touching the agent
panes or the conversation.

Every tab created by `qwen-code-tabs` gets both panes. A tab made some other way — by
hand with `tmux new-window`, by a wrapper that drives tmux itself, or one whose
list process died — is repaired on the next `qwen-code-tabs`, and immediately with
`qwen-code-tabs repair`.

| Key | Action |
| --- | --- |
| `Alt+1` … `Alt+9` | switch to a session tab |
| `Ctrl+t` | new tab in the current tab's directory (fresh session) |
| `Ctrl+w` | close the current tab |
| `Ctrl+g` | plain terminal tab in the current tab's directory |
| `Alt+arrows` | switch panes inside a tab, never into the list |

`Ctrl+t`, `Ctrl+g` and `Ctrl+w` are control characters and `Alt+1`…`Alt+9` are
digits, so both work in any keyboard layout. A letter under `Alt` does not: in a
non-Latin layout it arrives as a multi-byte character, and tmux matches only
single-byte Meta keys — that is why the letter shortcuts use `Ctrl`.

Quitting the agent does not close the tab: the pane turns into a shell in the
same directory, so any other command can be typed where the agent stood — start
it again, run a script, or look around. The tab stays until you exit that shell
too, or press `Ctrl+w`. `Ctrl+g` opens such a terminal tab straight away.

The list on the left is display only: it never takes the cursor, and nothing
typed reaches it — neither with the mouse nor with `Alt+arrows`. A click does
select its pane, because tmux selects whatever is under the mouse; the list then
hands the focus straight back to the agent, so `Ctrl+t` and `Ctrl+w` always act
on the tab and never on the list. It also shows what each tab is doing:

| Mark | Meaning |
| --- | --- |
| `●` yellow | the agent finished its turn and waits for you |
| `✖` red | the tab ended (the agent and then its shell exited); `Ctrl+w` closes it |

A tab is flagged only when nothing is happening: the text on screen has stopped
changing for `QWEN_CODE_TABS_IDLE` seconds (5 by default) **and** the agent does
not show its spinner. A CLI waiting for the model, and one whose turn runs on
subagents, repaints nothing for minutes — the spinner in its terminal title is
what tells it apart from an agent that waits for you. The mark clears as soon as
you switch to that tab.

The tab name and the directory under it follow the directory the agent works
in, not the one its process started in: `/cd` inside the CLI moves the agent, and
the CLI prints its directory into the terminal title. A name from a title is
used only when a directory of that name really sits next to or inside the
pane's own — a title of another shape changes nothing. Both title shapes
`Qwen Code - app` and `Cowork Code CLI | cowork` are understood.

<details>
<summary>Configuration</summary>

One file, `~/.config/qwen-code-tabs/config`, written in plain shell. Open it with
`qwen-code-tabs config`, inspect the result with `qwen-code-tabs info`. Environment variables
win over the file, and Qwen Code needs no changes.

| Setting | Default | Meaning |
| --- | --- | --- |
| `QWEN_CODE_TABS_CLI` | `qwen` | the agent CLI to launch |
| `QWEN_CODE_TABS_START_ARGS` | `--continue` | args that resume the last session; empty string disables resume |
| `QWEN_CODE_TABS_SESSION` | `qwen-code-tabs` | tmux session name |
| `QWEN_CODE_TABS_SIDEBAR_WIDTH` | `21` | width of the session list, in columns |
| `QWEN_CODE_TABS_IDLE` | `5` | seconds of silence after which a tab counts as waiting for you |
| `QWEN_CODE_TABS_DETACH` | `0` | `1` creates the session without attaching |

</details>

<details>
<summary>Other CLIs</summary>

Uncomment one line in the config file, or set it for a single run:

| CLI | `QWEN_CODE_TABS_CLI` |
| --- | --- |
| Qwen Code | `qwen` (default) |
| Claude Code | `claude` |
| Codex | `codex` |
| Bitrix24 Cowork Code CLI | `b24-cowork-code-cli` |

Resume flags differ between CLIs — set `QWEN_CODE_TABS_START_ARGS` to match, or to `""`
when there is nothing to resume:

```sh
QWEN_CODE_TABS_START_ARGS="--continue"   # qwen, claude, b24-cowork-code-cli
QWEN_CODE_TABS_START_ARGS=""             # no resume flag
```

Nothing is patched or proxied: `qwen-code-tabs` just runs your CLI in a tmux window next
to a session list.

A `QWEN_CODE_TABS_CLI` that is not on `PATH` is reported before any tab is opened, and
the message names the known CLIs that are installed.

</details>

<details>
<summary>How sessions work</summary>

- The first `qwen-code-tabs` starts a tmux session named `qwen-code-tabs` and resumes the most
  recent conversation in that directory.
- Every later tab (`qwen-code-tabs new`, `Ctrl+t`) starts fresh, so the same conversation
  never shows up twice.
- The list shows tmux windows, so it stays correct when you close a tab with
  `Ctrl+w`. A tab whose agent exited turns into a shell and stays; when that
  shell exits too, the tab keeps its last screen with `✖` until you close it.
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

Twenty-five checks against a private tmux socket — your own sessions are never
addressed: shell syntax, the list writes nothing while nothing changes, no
full-screen clear, the frame contents and the active-tab highlight, the width
being restored after a resize, a redraw on a tab switch, hidden tabs staying
silent, the `✖` and `●` marks, an agent whose title carries a spinner staying
unmarked, the tab taking its name from the title (`B24 - proj-b` and
`Cowork Code CLI | cowork`), a shell taking the pane over
when the agent exits, `qwen-code-tabs new` and `qwen-code-tabs shell` in an
isolated `HOME`, the key bindings the shipped tmux config defines, `install.sh`
in an isolated `PREFIX`/`HOME` (twice, to prove it stays idempotent), and
`qwen-code-tabs reload` restarting the running lists in place.

</details>

## License

MIT
