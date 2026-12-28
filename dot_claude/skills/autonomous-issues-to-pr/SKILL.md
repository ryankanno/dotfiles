---
name: autonomous-issues-to-pr
description: Use when the user wants to work through a repository's open GitHub issues unattended, in priority order, with one issue-to-pr run per issue on claude or opencode, and the next issue chosen to avoid merge conflicts with the PRs already open. Trigger phrases include "work the backlog", "prioritize the open issues and run issue-to-pr", "run issue-to-pr over the open issues", "work the issues autonomously", "keep going to the next issue", "fix the low hanging fruit". Not for one issue (/issue-to-pr) or for closing and labeling issues (/issue-triage).
---

# autonomous-issues-to-pr

Rank the open issues, agree the queue with the user, then run the
`issue-to-pr` skill once per issue in isolated workmux windows. When a run
ends, the runner merges the PR if it converged and is not critical, removes
its worktree, and starts the waiting issue that overlaps least with the open
PRs.

**You are the queue runner.** issue-to-pr's final message is a report for a
queue runner to read. That runner is this skill.

## Phase 1: Rank and curate

```bash
bash scripts/rank-issues.sh        # TSV: tier, ease, number, title, labels
```

The script sorts by priority label (tier 0 is the most urgent), then by
easiness. It prints the issues it excluded to stderr. Then **curate with
judgment**:

- Read the excluded list. Put back a tier 0 or 1 issue that one PR can fix.
- In a repository without priority labels, every issue is tier 3. Read the
  issues and order them by impact yourself.
- Drop an issue that is an investigation, an infra gate, or a decision to make.
- Drop near-duplicates (one PR closes one issue; note the twin).
- Drop an issue that another open issue must land before.
- Check that each candidate is still open and has no open PR.

## Phase 2: Predict the paths

For each issue on the shortlist, find the files its fix changes. Read the
issue, then search the code for the symbols and messages it names. Include
the tests, and the shared files the fix must touch (a changelog, a manifest, a
lockfile, generated output).

Write the queue file, highest priority first, one line per issue:

```
<issue number><TAB><path>,<path>,<folder>/
```

- Paths are relative to the repository root, as `gh pr view --json files` prints them.
- Use a folder when you know the area but not the file. It covers every file below it.
- The runner refuses a line without paths. When you cannot predict the paths,
  drop the issue or ask the user.

The paths are an estimate. They lower the chance of a conflict; they do not
rule one out.

## Phase 3: Intake, once for the whole queue

Show the queue (number, tier, one-line reason, predicted paths) and settle
these with the user. The windows then run unattended:

- **The final set and its order.**
- **Harness** (`AIP_HARNESS`): `claude` or `opencode`. For opencode, also the
  model (`AIP_MODEL`, default `lunaroute/deepseek-4.1-flash-1214`). `AIP_REVIEW`
  sets the review model on both.
- **Gate** (`AIP_GATE`): the project's gate command, or `discover`.
- **Concurrency** (`AIP_CONC`, default 1). At 1, each pick sees the finished
  PR's real files. Above 1, a pick knows only the predicted paths of the
  issues in flight. Each issue in flight holds two windows.

- **Merging** (`AIP_MERGE`, default `on`). Say this plainly: a merge uses
  `gh pr merge --admin`, which skips a required review, so no human sees that
  diff first. `off` leaves every PR for the human.

Two values are fixed. The grill is off, because nobody answers in the windows.
Every PR stays a **draft** during its review, because a repository with
auto-merge merges a ready PR on green CI before the review rounds end.

### What the runner merges

It squash-merges a PR only when all of these hold. Otherwise it leaves the PR
as it is, records `held: <reason>`, and continues with the queue.

- The verdict is `clean` or `converged`.
- The user is an admin of the repository.
- The PR is this loop's PR, and its head is the commit the last round reviewed.
- At least one CI check passed, and none failed or is pending.
- The issue has no critical label: `P0`, `P1`, `launch-blocker`,
  `regression`, `sev:critical`, `sev:major`.
- The PR changed no critical file: `.github/` or other CI config, a
  dependency lock file, or a path that names auth, security, secrets,
  credentials, migrations, releases or deploys.

## Phase 4: Run

From the repository root:

```bash
export AIP_STATE="$HOME/.local/state/autonomous-issues-to-pr/$(basename "$PWD")"
mkdir -p "$AIP_STATE"
nohup bash scripts/queue-runner.sh <queue.tsv> >> "$AIP_STATE/nohup.out" 2>&1 & disown
```

Before you start it, write `$AIP_STATE/intake-<date>.md`: the output of
`rank-issues.sh` with its exclusions, why you put back or dropped each issue,
how you predicted the paths, and the user's answers. Nothing else records
these decisions.

The state folder outlives the queue, so an issue in `results.md` is skipped in
every later queue too. To run one again, remove its line; the earlier run stays
in `runs/`.

For each free slot, the runner counts how many of an issue's predicted paths
are in an open PR or in an issue in flight. It takes the lowest count, and the
queue order breaks a tie. So a lower-priority issue runs first when the
higher-priority one overlaps. The log records each pick and its count.

The runner moves on after every verdict, also `blocked`. To restart after a
crash, run the same command: finished issues are skipped and live windows are
adopted.

## Phase 5: Monitor and collect

Poll every 30 to 60 minutes, one line per poll:

```bash
tail -n 3 "$AIP_STATE/results.md" "$AIP_STATE/queue-runner.log"
```

The log ends with `queue-runner exit` when the queue is done. Each finished
run adds one line to `results.md`: issue, verdict, PR, and `merged` or
`held: <reason>`.

| Verdict | Meaning |
| --- | --- |
| `clean`, `converged` | the review ended with nothing left to fix |
| `capped-unrecovered` | blocking findings remain after the last refine round |
| `blocked` | the loop stopped; its report says why |
| `INCOMPLETE` | no report after `AIP_GRACE` minutes (default 720) |
| `DISPATCH-FAILED` | the window did not start; read `queue-runner.log` |

The full report is `$AIP_STATE/reports/<n>.md`. Read reports from files, never
from a window capture, which truncates.

Do not redispatch a `blocked` run on your own. Put it in the final summary.

## Phase 6: Report and clean up

Report the merged PRs, then the held PRs with their reasons, then the blocked
runs. Verify each merged PR with `gh pr view <n> --json state,mergeCommit`.
Name each held PR that had an overlap above 0: it can conflict.

The runner removes the worktree of each PR it merged, unless the worktree holds
work that was not merged; the log says `kept the worktree`. A held PR keeps its
worktree. After the human merges one, remove it with `workmux rm <branch>`.

**Never merge or ready a held PR yourself.** The hold is the human's decision.

Then append to `$AIP_STATE/notes.md`, dated: each point where the run went wrong,
stalled, or needed a human, with the run's `id`, and the change to this skill
or to issue-to-pr that would prevent it. Write "nothing" when there is none.

## Logs, for improving this skill

`$AIP_STATE` keeps one folder per run, `runs/<time>-<issue>/`:

| Part | Holds |
| --- | --- |
| `run.json` | verdict, outcome, minutes, rounds, reviewer tokens, overlap, predicted and changed files, settings, versions, and `missing`: what could not be saved |
| `prompt.md`, `report.md`, `capture.txt` | what the window got, reported and last showed |
| `sessions/` | the full transcripts of the coordinator and the implementer |
| `pr-loop/` | each review round: findings, critic output, tokens, exit codes |

`runs.jsonl` has every `run.json`, one per line. For example, the runs that did
not merge, and the files the prediction missed:

```bash
jq -r 'select(.outcome != "merged") | [.id, .verdict, .outcome] | @tsv' "$AIP_STATE/runs.jsonl"
jq -c '{id, missed: [.changed[] as $c | select(any(.predicted[]; . as $p | $c | startswith($p)) | not) | $c]}' "$AIP_STATE/runs.jsonl"
```

Transcripts hold whatever the agents read. Keep the folder local; do not
commit it or post from it.

## Cautions

- Never edit `queue-runner.sh` while it runs: bash reads the file as it goes.
  Stop it, edit, relaunch.
- If a PR is not a draft while its loop runs, run `gh pr ready --undo <n>`
  before CI ends.

## Files

| Path | Purpose |
| --- | --- |
| `scripts/rank-issues.sh` | ranks the open issues by priority, then easiness |
| `scripts/queue-runner.sh` | picks, dispatches, merges and cleans up |
| `scripts/archive-run.sh` | saves one run's evidence to `runs/` |
| `scripts/runner-prompt-template.md` | the prompt for each window |
