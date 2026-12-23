Run from the repository root. Neither test contacts Codex.

```sh
./tests/smoke.sh
expect tests/widget.exp
```

The Bash suite uses a fake Codex CLI. It checks arguments, prompts, CLI resume
and expiry, deleted threads, widget isolation, invalid syntax, duplicates and
control characters. The fixture check covers prompt content only.

The Expect suite drives a clean interactive zsh. It checks ordinary Enter,
literal insertion, selection by number and arrow, recall, follow-up context,
Escape, reset, queued Enter during a slow request and failed responses.
