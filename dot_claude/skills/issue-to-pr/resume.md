# Resuming a PR

issue-to-pr §2 and its pane-death policy link here when an open PR
already exists on the loop's branch.

If no pane runs on the worktree, reopen it without a prompt:

```bash
workmux open <handle>
```

Fill the dispatch prompt from
[`dispatch-prompt-template.md`](dispatch-prompt-template.md) with its
"Resuming" section, then write it to an absolute path outside the
worktree. Never a re-entry text of your own. Its refine-round count and
its convergence flag come from what this prints:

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

Then wait for the pane and send the prompt:

```bash
# opencode layouts only; a claude layout has no status line to wait for
$HOME/.claude/skills/issue-to-pr/tools/pane-ready.sh --target <handle> --layout <layout>
workmux send <handle> "Read <prompt-file> and follow it."
```

Do not send when pane-ready exits non-zero. Verify the delivery with
`workmux capture <handle>`.
