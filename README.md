# c.sh

Type `# what's listening on port 8080` in zsh and press **Enter**. Codex puts a command on the same line, ready to edit. **You decide whether to run it.**

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="assets/picker.png">
  <img src="assets/recording.webp" width="800" alt="In zsh, # show disk usage offers df and du. I pick du, run it, then ask for kilobytes and edit the resulting command.">
</picture>

<sub>Recorded in zsh with live Codex responses. Waits shortened, keys and selection highlighted. <a href="assets/picker.png">Still frame</a></sub>

I [turned off AI autocomplete in my terminal](https://nebezb.com/no-more-ai/). I still missed being able to ask for a command. So I gave `#` a job.

## Try it

You'll need a signed-in [Codex CLI](https://github.com/openai/codex), Bash and [jq](https://jqlang.org/). The whole thing is [one shell script](c.sh). Read it first, then try it in an interactive zsh session.

```zsh
git clone https://github.com/nebez/c.sh.git
source ./c.sh/c.sh
```

Now type this at the prompt.

```text
# show disk usage
```

Usually you get one command. When there are a few useful answers, you get up to three in one request. Press **1**, **2** or **3** to pick one, or use **↑ ↓** and **Enter**. **Esc** takes you back to the question.

The command is yours to edit. Press **Enter** to run it or **Ctrl-C** to discard it.

To keep it in new tabs, add `source /absolute/path/to/c.sh` to the end of `~/.zshrc`, pointing to the file. No daemon, plugin manager or separate picker.

> [!IMPORTANT]
> A single leading `#` sends the line to Codex when you press Enter, even if you normally use it for comments. Use `##` to bypass c.sh. Your usual shell rules still apply. Shebangs, multiline buffers and ordinary commands keep their existing Enter behavior.

## Keep going

After choosing `du -sh .` in the demo, I asked `# in kilobytes instead`. Codex got the command I picked and returned `du -sk .`.

| At the prompt | What happens |
| --- | --- |
| `#` | Reopen the last result instantly, with your pick highlighted. |
| `# only PDFs` | Ask a follow-up about the previous suggestion. |
| `# /new` | Clear the last result. |
| `# /new find large files` | Start fresh with a question. |

The widget reuses one result for five minutes in the same directory and shell. Repeating a question uses that result too. Follow-ups include the last question and the selected suggestion, before any edits. c.sh doesn't read your shell history.

## Just print the command

Sourcing the script in zsh or Bash defines `c`. The Enter widget is zsh-only. If you only want the CLI, run `./c.sh` from the checkout or put the executable on your PATH as `c`.

```console
$ c find files larger than 100 MB
find . -type f -size +100M
$ c only PDFs
find . -type f -name '*.pdf' -size +100M
```

The CLI prints one answer unless you ask for alternatives. It accepts stdin and keeps its own Codex conversation, separate from the zsh widget.

```bash
echo "find TODO comments recursively" | c
c --new "show two ways to list hidden files"
c --help
```

<details>
<summary>Options, models and troubleshooting</summary>

| CLI option | Purpose |
| --- | --- |
| `--new` | Skip the previous CLI conversation. |
| `-w`, `--window SECONDS` | Resume in the same directory within this window (default 300 seconds). |
| `-m`, `--model MODEL` | Override `C_MODEL` or the Codex default. |
| `-r`, `--reasoning-effort LEVEL` | Change reasoning effort (default `low`). |
| `-v`, `-vv` | Show diagnostics or full events on stderr. Full events can contain private information. |
| `--zsh` | Print the widget for `source <(c --zsh)` if `c` is on your PATH. |

Each uncached question starts `codex exec`. I used `export C_MODEL=gpt-6-luna` for the demo. Model availability varies by account. Use `unset C_MODEL` to go back to the default.

If Enter behaves like it did before, run `source /absolute/path/to/c.sh` in that tab after other zsh bindings load. To check the backend separately, try `c -v --new "print the working directory"`.

Tested on macOS with Bash 3.2, zsh 5.9 and Codex CLI 0.180.0. [Run the offline tests](tests/README.md).

</details>

<details>
<summary>What gets sent and saved?</summary>

The prompt includes the question, OS, shell, which of `rg fd jq git gfind gsed` are on PATH, and any follow-up context. `C_CONTEXT_ENV_VARS` lets you opt in to sending additional environment values by listing their names, separated by spaces.

Codex starts in a temporary directory with a read-only sandbox. c.sh ignores user config and disables shell tools, web search, plugins and hooks. The widget uses ephemeral requests and keeps the last result in shell memory. It checks zsh syntax, which can't tell you whether a command is safe or correct.

Codex saves standalone CLI conversations. c.sh stores the last thread ID, directory and timestamp in `last.json` under `C_STATE_DIR` (default `$XDG_STATE_HOME/c` or `~/.local/state/c`). If the saved thread has disappeared, c.sh tries once with a fresh thread.

</details>
