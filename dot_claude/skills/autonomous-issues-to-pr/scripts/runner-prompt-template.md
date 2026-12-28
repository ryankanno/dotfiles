Triage-then-ship, unattended: run the issue-to-pr skill on GitHub issue #__N__, in the repository this worktree is a checkout of (run `gh repo view --json nameWithOwner` to confirm).

This is a QUEUE RUN — intake is pre-settled below. Do not wait for confirmation at any intake step, do not grill, do not ask the user anything. Where the loop leaves a decision open, decide it yourself from the evidence and record the call in the brief and the final report.

Pre-settled intake:
- Task source: gh issue #__N__ — `gh issue view __N__ --json title,body`. The brief = title, body, acceptance criteria if present, source locator. Write it per the skill, condensed if long.
- Parameters, passed to the skill as written: `#__N__ __RUN_ARGS__ grill=off`
- Gate: __GATE__  ("discover" means: discover per the skill; report blocked rather than inventing one)
- Reviewer: the manifest default binding with its default effort, timeout, tool cap and token budget.
- Grill: OFF.
- PR mode: DRAFT, always. File the PR with `gh pr create --draft` (body still says "Closes #__N__"). This repo auto-merges non-draft PRs on green CI, and a non-draft PR will merge before the review rounds complete (observed: PR #10700). Keep the PR in draft through every review and refine round, and LEAVE IT IN DRAFT at loop end. Never run `gh pr ready` and never merge — the queue runner checks the PR after your report and decides.

Run the whole loop exactly as the issue-to-pr skill defines it: the idempotency check first (branch-name.sh; an existing PR for the same source means resume, not create), dispatch the implementer window, the verified PR (body says "Closes #__N__"; verify head yourself), review rounds over the PR's ref range, refine rounds up to the skill's own cap, convergence, and the final report per step 8. The loop never closes the issue, never merges, never force-pushes.

Write your final report verbatim to __STATE_DIR__/reports/__N__.md (in addition to the skill's own cache copy), then speak the same report as your final message. The report states the PR number and that it is left as a DRAFT for the queue runner. Keep the report template's PR, Verdict and Rounds lines as they are: the runner reads them. A blocked loop reports blocked — never mask it as clean.
