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
cowork kill       # close every tab
cowork info       # which CLI and flags are in use
```

| Key | Action |
| --- | --- |
| `Alt+1` … `Alt+9` | switch to a session tab |
| `Alt+j` / `Alt+k` | next / previous tab |
| `Alt+n` | new tab in the current tab's directory (fresh session) |
| `Alt+w` | close the current tab |
| `Alt+arrows` | switch panes inside a tab, never into the list |

Keys work in any layout: tmux sees the character, so with the Russian layout
`Alt+т` / `Alt+о` / `Alt+л` / `Alt+ц` do what `Alt+n` / `Alt+j` / `Alt+k` /
`Alt+w` do.

The list on the left is display only: it never takes the cursor, and nothing
typed reaches it — neither with the mouse nor with `Alt+arrows`. It also shows
what each tab is doing:

| Mark | Meaning |
| --- | --- |
| `●` yellow | the agent finished a turn and waits for you |
| `✖` red | the agent exited; the tab stays until `Alt+w` closes it |

A tab is flagged once its output has stopped for `COWORK_TABS_IDLE` seconds
(5 by default), so a working agent is not marked. The mark clears as soon as
you switch to that tab.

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

</details>

<details>
<summary>How sessions work</summary>

- The first `cowork` starts a tmux session named `cowork` and resumes the most
  recent conversation in that directory.
- Every later tab (`cowork new`, `Alt+n`) starts fresh, so the same conversation
  never shows up twice.
- The list shows tmux windows, so it stays correct when you close a tab with
  `Alt+w`; a tab whose agent exited keeps its last screen with `✖` until you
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

## License

MIT
