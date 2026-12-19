# Resuming a PR

issue-to-pr §2 and its pane-death policy link here when an open PR
already exists on the loop's branch.

Read the round state before you open anything. Fill the dispatch prompt
from [`dispatch-prompt-template.md`](dispatch-prompt-template.md) with
its "Resuming" section, using what this prints, and write the prompt to
an absolute path outside the worktree. Never a re-entry text of your
own.

```bash
$HOME/.claude/skills/issue-to-pr/tools/resume-state.sh <owner/repo> <n>
```

`refine_rounds` is the count. `newest_finished` is the kind of the
newest finished round: the convergence flag reads `was` when it is
`convergence`, and `was not` otherwise. When it exits 1 (the PR has no
`rounds.txt`), use the template's unknown-count bullet and leave out
its convergence-flag bullet. On exit 2, fix the call or the environment
and run it once more. On a second exit 2, or an exit other than 0, 1 or
2, open no pane: the loop ends `blocked` with the script's stderr line.
If the prior run left
`$HOME/.cache/pr-loop/<owner/repo>/pr-<n>/final-report.md`, read it and
carry its verdict forward into the resume: a capped-unrecovered resume
inherits the remaining findings instead of rediscovering them, and a
blocked resume inherits its reason.

A window whose name ends in `<handle>` means a pane already runs:

```bash
tmux list-windows -a -F '#{session_name}:#{window_name}' | awk -F: -v h="<handle>" '{ n = split($NF, a, " "); if (a[n] == h) print }'
```

If it prints nothing, reopen the pane without a prompt. Two lines mean
two sessions hold the handle: pass the full `<session>:<window>` pair as
pane-ready's `--target`, not to a `workmux` command, or stop instead of
picking one.

```bash
workmux open <handle>
```

Verify the pane binary with tmux, the check §3 makes for every layout.
A fresh pane runs its shell for a moment, so repeat until one of the
printed lines names the harness binary.
After a few repeats that show only the shell, stop and report blocked
instead of sending:

```bash
tmux list-panes -a -F '#{window_name}|#{pane_current_command}' | grep -F -- "<handle>|"
```

For an opencode layout only, wait for its status bar:

```bash
# opencode layouts only; a claude pane shows no agent and model bar
$HOME/.claude/skills/issue-to-pr/tools/pane-ready.sh --target <handle> --layout <layout>
```

Do not send when pane-ready exits non-zero. Then send the prompt and
verify the delivery right after the send:

```bash
workmux send <handle> "Read <prompt-file> and follow it."
workmux capture <handle>
```

When the capture shows no sign of the instruction, resend at most once
and verify that send the same way. Never resend twice.
