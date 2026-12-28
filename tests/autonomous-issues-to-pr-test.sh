#!/usr/bin/env bash
# Runs the autonomous-issues-to-pr scripts against stub gh, workmux, git and tmux
# commands, so no case opens a window or reaches GitHub.
set -u

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)/dot_claude/skills/autonomous-issues-to-pr/scripts"
ROOT="$(mktemp -d)" || exit 1
# Background cases must end before their folders go.
trap 'wait; rm -r "$ROOT"' EXIT
FAILS=0

check() { # name expected actual
  if [ "$2" = "$3" ]; then
    echo "ok   $1"
  else
    printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    FAILS=$((FAILS + 1))
  fi
}

contains() { # name needle file
  if grep -qF -- "$2" "$3" 2>/dev/null; then check "$1" yes yes; else check "$1" "$2" "not in $3"; fi
}

# Written once: macOS scans each new executable for about a second on its first run.
write_stubs() {
  mkdir "$ROOT/bin" "$ROOT/tools"
  cat >"$ROOT/bin/workmux" <<'EOF'
#!/bin/bash
echo "workmux $*" >>"$WS/calls"
if [ "$1" = add ]; then
  n="${2##*-}"
  echo "$n" >>"$WS/order"
  # The issue's PR opens with these files.
  [ -f "$WS/touch/$n" ] && cat "$WS/touch/$n" >>"$WS/prfiles"
fi
[ "$1" = list ] && [ -f "$WS/live" ] && cat "$WS/live"
exit 0
EOF
  # Each poll, the loops in flight finish and write their reports. workmux wait
  # always answers done, as opencode does between turns.
  cat >"$ROOT/bin/sleep" <<'EOF'
#!/bin/bash
if [ -f "$WS/pause-once" ]; then mv "$WS/pause-once" "$WS/paused"; exit 0; fi
for m in "$WS"/state/running/*.marker; do
  [ -e "$m" ] || continue
  n="$(basename "$m" .marker)"
  sed "s/@N@/$n/g" "$WS/report" >"$WS/state/reports/$n.md"
done
exit 0
EOF
  cat >"$ROOT/bin/gh" <<'EOF'
#!/bin/bash
case "$*" in
  *"--json files"*)
    if [ -f "$WS/gh-fail-once" ]; then mv "$WS/gh-fail-once" "$WS/gh-failed"; exit 1; fi
    cat "$WS/prfiles" ;;
  "issue list"*) cat "$WS/issues.json" ;;
  *)
    echo "gh $*" >>"$WS/calls"
    # The real --jq filters run on the fixtures.
    filter=.
    args=("$@")
    for i in "${!args[@]}"; do [ "${args[$i]}" = --jq ] && filter="${args[$((i + 1))]}"; done
    case "$*" in
      "repo view"*) jq -r "$filter" "$WS/repo.json" ;;
      "pr view"*) sed "s/@N@/${3#10}/g" "$WS/pr.json" | jq -r "$filter" ;;
      "pr checks"*) jq -r "$filter" "$WS/checks.json" ;;
      "issue view"*) jq -r "$filter" "$WS/issue.json" ;;
      "api"*) jq -r "$filter" "$WS/changed.json" ;;
      "pr merge"*) [ ! -f "$WS/merge-fails" ] ;;
    esac ;;
esac
EOF
  cat >"$ROOT/bin/git" <<'EOF'
#!/bin/bash
echo "git $*" >>"$WS/calls"
case "$*" in
  "worktree list"*) printf 'worktree /w/one\nbranch refs/heads/loop/gh-one\n' ;;
  *"status --porcelain"*) [ ! -f "$WS/dirty" ] || cat "$WS/dirty" ;;
  *"rev-parse HEAD"*) echo aaaaaaa1111 ;;
  "symbolic-ref"*) echo main ;;
esac
EOF
  cat >"$ROOT/bin/tmux" <<'EOF'
#!/bin/bash
echo "claude x qrun-issue-1"
for n in 2 3; do echo "2.1.337 x qrun-issue-$n"; done
EOF
  # Sessions: this run's two windows, an earlier attempt, and another loop.
  cat >"$ROOT/bin/opencode" <<'EOF'
#!/bin/bash
case "$*" in
  "session list"*) cat "$WS/sessions.json" ;;
  "session export"*) [ ! -f "$WS/export-fails" ] && echo "{\"id\":\"$3\"}" ;;
  --version) echo "opencode v9" ;;
esac
EOF
  cat >"$ROOT/tools/pane-config.sh" <<'EOF'
#!/bin/bash
echo "pane-config $*" >>"$WS/calls"
[ ! -f "$WS/bad-model" ]
EOF
  cat >"$ROOT/tools/pane-ready.sh" <<'EOF'
#!/bin/bash
echo "pane-ready $*" >>"$WS/calls"
EOF
  chmod +x "$ROOT"/bin/* "$ROOT"/tools/*
}
write_stubs

new_case() {
  # An empty WS would point every fixture path at the root folder.
  WS="$(mktemp -d "$ROOT/case.XXXXXX")" || { echo "FAIL cannot create a case folder"; exit 1; }
  export WS
  mkdir -p "$WS/tools" "$WS/scripts" "$WS/touch"
  ln -s "$ROOT"/tools/* "$WS/tools/"
  : >"$WS/calls"
  : >"$WS/prfiles"
  # The source tree names scripts executable_*; deploy them as chezmoi does.
  for f in "$SCRIPTS"/*; do
    cp "$f" "$WS/scripts/$(basename "$f" | sed 's/^executable_//')"
  done

  # A PR that is safe to merge; each case spoils one part.
  cat >"$WS/report" <<'EOF'
- **PR:** https://github.com/o/r/pull/10@N@
- **Verdict:** converged

## Rounds

| Round | SHA | Verdict | Run by | Comment |
|---|---|---|---|---|
| 1 | bbbbbbb | 2 finding(s). | implementer | url |
| 2 | aaaaaaa | converged | implementer | url |

## Ratification
EOF
  echo '{"nameWithOwner":"o/r","viewerPermission":"ADMIN","defaultBranchRef":{"name":"main"}}' >"$WS/repo.json"
  echo '{"state":"OPEN","isDraft":true,"headRefName":"loop/gh-one","headRefOid":"aaaaaaa1111","baseRefName":"main","isCrossRepository":false,"body":"Closes #@N@"}' >"$WS/pr.json"
  echo '[{"bucket":"pass"},{"bucket":"skipping"}]' >"$WS/checks.json"
  echo '{"labels":[{"name":"bug"}]}' >"$WS/issue.json"
  echo '[{"filename":"docs/author.md"}]' >"$WS/changed.json"
  cat >"$WS/sessions.json" <<'EOF'
[{"id":"ses_coord","updated":9999999999999,"directory":"/w/qrun-issue-1"},
 {"id":"ses_impl","updated":9999999999999,"directory":"/w/loop-gh-one"},
 {"id":"ses_old","updated":1000,"directory":"/w/qrun-issue-1"},
 {"id":"ses_other","updated":9999999999999,"directory":"/w/loop-gh-two"}]
EOF
  mkdir -p "$WS/home/.cache/pr-loop/o/r/pr-101/round-1" "$WS/home/.cache/pr-loop/o/r/pr-101/round-2"
  echo '{"round":2,"cumulative_tokens":42}' >"$WS/home/.cache/pr-loop/o/r/pr-101/round-2/round.json"
}

run_queue() { # extra env assignments
  env PATH="$ROOT/bin:$PATH" HOME="$WS/home" AIP_STATE="$WS/state" AIP_TOOLS="$WS/tools" \
    AIP_REPO="$WS" AIP_POLL=0 "$@" \
    perl -e 'alarm 30; exec @ARGV' bash "$WS/scripts/queue-runner.sh" "$WS/queue.tsv" >"$WS/out" 2>&1
}
order() { [ ! -f "$WS/order" ] || tr '\n' ' ' <"$WS/order"; }

last() { tail -n 1 "$WS/state/results.md"; }
merges() { grep -c '^gh pr merge' "$WS/calls"; }
run_dir() { echo "$WS"/state/runs/*-"$1"; }
field() { jq -r "$1" "$(run_dir 1)/run.json" 2>/dev/null; }
sessions() { ls "$(run_dir 1)/sessions" 2>/dev/null | tr '\n' ' '; }

# Each case runs in the background, in its own folder; the end of the file collects them.
new_case
{
printf '1\tsrc/a.sh\n2\tsrc/a.sh\n3\tdocs/b.md\n' >"$WS/queue.tsv"
echo src/a.sh >"$WS/touch/1"
run_queue AIP_HARNESS=opencode AIP_MODEL=p/m
check "a finished issue's PR pushes the overlapping issue behind a clean one" "1 3 2 " "$(order)"
contains "opencode config carries harness and model" "pane-config --harness opencode --model p/m --out" "$WS/calls"
contains "window starts from the config" "--config" "$WS/calls"
contains "opencode pane waits for the Mp agent" "pane-ready --target qrun-issue-1 --agent Mp" "$WS/calls"
contains "prompt passes the harness and the model" "harness=opencode model=p/m" "$WS/state/prompts/1.md"
check "no placeholder is left in the prompt" "" "$(grep -oE '__[A-Z_]+__' "$WS/state/prompts/1.md")"
run_queue AIP_HARNESS=opencode AIP_MODEL=p/m
check "a rerun skips finished issues" "1 3 2 " "$(order)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/lib/\n2\tdocs/b.md\n' >"$WS/queue.tsv"
echo src/lib/deep/x.sh >"$WS/prfiles"
run_queue AIP_HARNESS=claude 'AIP_GATE=just a && just b'
check "a predicted folder overlaps a file below it" "2 1 " "$(order)"
contains "claude config has no model" "pane-config --harness claude --out" "$WS/calls"
contains "the gate reaches the prompt verbatim" "just a && just b" "$WS/state/prompts/1.md"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n2\tsrc/ab.sh\n' >"$WS/queue.tsv"
echo src/a.sh >"$WS/prfiles"
touch "$WS/gh-fail-once"
run_queue AIP_HARNESS=claude
check "a failed PR read delays the pick instead of counting as no overlap" "2 1 " "$(order)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n2\tsrc/a.sh\n3\tdocs/b.md\n' >"$WS/queue.tsv"
run_queue AIP_HARNESS=claude AIP_CONC=2
check "an issue in flight counts as busy before its PR exists" "1 3 2 " "$(order)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n2\tdocs/b.md\n' >"$WS/queue.tsv"
echo "x qrun-issue-1" >"$WS/live"
run_queue AIP_HARNESS=claude AIP_CONC=2
check "a live window from a crashed run is not dispatched again" "2 " "$(order)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n2\t\n' >"$WS/queue.tsv"
run_queue AIP_HARNESS=claude
check "an issue without predicted paths is refused" "2:" "$?:$(order)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
touch "$WS/bad-model"
run_queue AIP_HARNESS=opencode
check "a rejected model stops the queue before any window" "2:" "$?:$(order)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
touch "$WS/pause-once"
run_queue AIP_HARNESS=opencode
check "a window that is done without a report is not collected" "| 1 | converged | PR #101 | merged |" "$(tail -n 1 "$WS/state/results.md")"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
touch "$WS/pause-once"
mkdir -p "$WS/state/reports"
echo "- **Verdict:** blocked (x)" >"$WS/state/reports/1.md"
run_queue AIP_HARNESS=opencode
check "a report from an earlier run does not end the new run" "| 1 | converged | PR #101 | merged |" "$(tail -n 1 "$WS/state/results.md")"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n2\tsrc/b.sh\n' >"$WS/queue.tsv"
run_queue AIP_HARNESS=claude
check "a converged PR merges and the queue continues" "1 2 :2" "$(order):$(merges)"
contains "the merge is pinned to the reviewed head" "gh pr merge 101 --squash --admin --match-head-commit aaaaaaa1111" "$WS/calls"
contains "the merged worktree is removed" "workmux rm -f loop/gh-one" "$WS/calls"
contains "local main catches up" "git merge --ff-only origin/main" "$WS/calls"
contains "each issue starts from the remote main" "--base origin/main" "$WS/calls"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
echo ' M x' >"$WS/dirty"
run_queue AIP_HARNESS=claude
check "a merged worktree with uncommitted work is kept" "1:0" "$(merges):$(grep -c 'rm -f loop/' "$WS/calls")"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
touch "$WS/merge-fails"
run_queue AIP_HARNESS=claude
check "a failed merge is held" "| 1 | converged | PR #101 | held: gh pr merge failed |" "$(last)"
contains "a failed merge returns the PR to draft" "gh pr ready 101 --undo" "$WS/calls"
} >"$WS/case.out" 2>&1 &

held() { # name reason [env assignment], after the caller spoils a fixture
  printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
  {
    run_queue AIP_HARNESS=claude "${@:3}"
    check "held: $1" "0:held: $2" "$(merges):$(last | awk -F' [|] ?' '{ print $4 }')"
  } >"$WS/case.out" 2>&1 &
}
new_case; sed -i.bak 's/converged$/not ratified: stopped with Stop: clean/' "$WS/report"
held "a verdict that only mentions clean" "verdict INCOMPLETE"
new_case; sed -i.bak 's/^- .*Verdict.*/- **Verdict:** capped-unrecovered/' "$WS/report"
held "findings remain" "verdict capped-unrecovered"
new_case; sed -i.bak 's/aaaaaaa1111/ccccccc2222/' "$WS/pr.json"
held "the head moved after the review" "the head is not the reviewed commit"
new_case; echo '{"labels":[{"name":"P1"}]}' >"$WS/issue.json"
held "a critical label" "critical label P1"
new_case; echo '[{"filename":"a.md"},{"filename":".github/workflows/eval.yml"}]' >"$WS/changed.json"
held "a CI workflow" "critical file .github/workflows/eval.yml"
new_case; echo '[{"filename":"b.md","previous_filename":"src/auth/login.ts"}]' >"$WS/changed.json"
held "an auth file renamed away" "critical file src/auth/login.ts"
new_case; echo '[{"filename":"web/pnpm-lock.yaml"}]' >"$WS/changed.json"
held "a lock file" "critical file web/pnpm-lock.yaml"
new_case; echo '[{"bucket":"pass"},{"bucket":"pending"}]' >"$WS/checks.json"
held "a pending check" "a CI check has not passed"
new_case; echo '[]' >"$WS/checks.json"
held "no CI" "no CI check passed"
new_case; sed -i.bak 's/Closes #@N@/Closes #1@N@/' "$WS/pr.json"
held "a PR for another issue" "the PR is not this loop's PR for #1"
new_case; sed -i.bak 's/ADMIN/WRITE/' "$WS/repo.json"
held "a repository the user does not own" "not an admin of o/r"
new_case; rm "$WS/issue.json"
held "labels that cannot be read" "cannot read the issue labels"
new_case
held "merging switched off" "merging is off" AIP_MERGE=off

new_case
{
printf '1\tsrc/a.sh,docs/\n2\tsrc/b.sh\n' >"$WS/queue.tsv"
echo src/b.sh >"$WS/prfiles"
run_queue AIP_HARNESS=opencode AIP_MODEL=p/m
check "a run records its result" "1 converged merged 101" "$(field '"\(.issue) \(.verdict) \(.outcome) \(.pr)"')"
check "a run records its settings and versions" "opencode p/m discover opencode v9" "$(field '"\(.harness) \(.model) \(.gate) \(.versions.harness)"')"
check "a run records predicted and changed files" '["src/a.sh","docs/"] ["docs/author.md"] 0' "$(field '"\(.predicted|tojson) \(.changed|tojson) \(.overlap)"')"
check "a run records its rounds and tokens" "2 42" "$(field '"\(.rounds) \(.reviewer_tokens)"')"
check "a run records how long it took" "true" "$(field '.minutes >= 0 and .started != null')"
check "a complete archive misses nothing" "[]" "$(field '.missing|tojson')"
check "only this run's sessions are exported" "ses_coord.json ses_impl.json " "$(sessions)"
check "the run keeps prompt, report, capture and rounds" "yes" "$(cd "$(run_dir 1)" 2>/dev/null && [ -s prompt.md ] && [ -s report.md ] && [ -f capture.txt ] && [ -s pr-loop/round-2/round.json ] && echo yes)"
check "transcripts are private" "drwx------" "$(ls -ld "$(run_dir 1)" 2>/dev/null | cut -c1-10)"
check "one line per run, in one file" "1 2 " "$(jq -r .issue "$WS/state/runs.jsonl" 2>/dev/null | tr '\n' ' ')"
contains "the log keeps every candidate's overlap" "overlaps: #1=0 #2=1" "$WS/state/queue-runner.log"
contains "the log keeps the queue" "queue: 1	src/a.sh,docs/" "$WS/state/queue-runner.log"
run_queue AIP_HARNESS=opencode AIP_MODEL=p/m
contains "a skipped issue is logged" "skipped #1: already in results.md" "$WS/state/queue-runner.log"
sed -i.bak '/^| 1 /d' "$WS/state/results.md"
run_queue AIP_HARNESS=opencode AIP_MODEL=p/m
check "a rerun keeps the earlier run" "2" "$(ls -d "$WS"/state/runs/*-1 2>/dev/null | wc -l | tr -d ' ')"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
touch "$WS/export-fails"
run_queue AIP_HARNESS=opencode
check "a failed export is named and does not stop the merge" 'merged ["session ses_coord","session ses_impl"]' "$(field '"\(.outcome) \(.missing|tojson)"')"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
echo "- **Verdict:** blocked (x)" >"$WS/report"
run_queue AIP_HARNESS=opencode
check "a run without a PR exports every loop session of its time" "ses_coord.json ses_impl.json ses_other.json " "$(sessions)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
for d in qrun-issue-1 loop-gh-one loop-gh-two; do
  mkdir -p "$WS/home/.claude/projects/-w--worktrees-$d"
  echo '{}' >"$WS/home/.claude/projects/-w--worktrees-$d/s.jsonl"
  touch -t 203001010000 "$WS/home/.claude/projects/-w--worktrees-$d/s.jsonl"
done
run_queue AIP_HARNESS=claude
check "a claude run keeps its transcripts" "-w--worktrees-loop-gh-one -w--worktrees-qrun-issue-1 " "$(sessions)"
} >"$WS/case.out" 2>&1 &

new_case
{
printf '1\tsrc/a.sh\n' >"$WS/queue.tsv"
ln -sf "$(command -v false)" "$WS/tools/pane-ready.sh"
run_queue AIP_HARNESS=opencode
check "a failed dispatch is archived too" "DISPATCH-FAILED" "$(field .verdict)"
} >"$WS/case.out" 2>&1 &

new_case
{
cat >"$WS/issues.json" <<'EOF'
[{"number":1,"title":"typo in docs","labels":[]},
 {"number":2,"title":"crash on start","labels":[{"name":"P0"}]},
 {"number":3,"title":"slow list","labels":[{"name":"P1"}]},
 {"number":4,"title":"epic: rework","labels":[{"name":"P0"}]},
 {"number":5,"title":"wrong exit","labels":[{"name":"bug"},{"name":"P2"}]},
 {"number":6,"title":"unlabelled","labels":[]}]
EOF
ranked="$(PATH="$ROOT/bin:$PATH" bash "$WS/scripts/rank-issues.sh" 2>"$WS/err" | cut -f3 | tr '\n' ' ')"
check "issues rank by priority, then easiness" "2 3 5 1 6 " "$ranked"
contains "an excluded issue is reported" "#4" "$WS/err"
} >"$WS/case.out" 2>&1 &

wait
cat "$ROOT"/case.*/case.out
FAILS=$(cat "$ROOT"/case.*/case.out | grep -c '^FAIL')
for c in "$ROOT"/case.*; do
  grep -q '^ok' "$c/case.out" 2>/dev/null || { echo "FAIL $c reported nothing"; FAILS=$((FAILS + 1)); }
done

echo
[ "$FAILS" -eq 0 ] && echo "all passed" || { echo "$FAILS failed"; exit 1; }
