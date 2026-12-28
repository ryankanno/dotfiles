#!/bin/bash
# queue-runner.sh — rolling dispatcher of unattended issue-to-pr runs.
# One orchestrator window per issue; at most AIP_CONC issues in flight.
# Each free slot takes the waiting issue whose predicted paths overlap least
# with the open PRs and the issues in flight; queue order breaks a tie.
# Idempotent: issues already in results.md are skipped; live windows from a
# crashed run are adopted. Bash 3.2 safe.
#
# Usage: queue-runner.sh <queue.tsv>
#   One line per issue, highest priority first:
#   <issue number> TAB <predicted paths, comma-separated; a folder covers its files>
# Environment:
#   AIP_STATE    state and log dir (required — created if missing)
#   AIP_HARNESS  claude|opencode (default: the harness that runs this)
#   AIP_MODEL    opencode model (default lunaroute/deepseek-4.1-flash-1214)
#   AIP_REVIEW   review model (default: issue-to-pr's own default)
#   AIP_CONC     max issues in flight (default 1; each issue holds 2 windows)
#   AIP_GATE     gate command, or "discover" (default discover)
#   AIP_MERGE    on|off (default on): merge a clean or converged, non-critical PR
#                and remove its worktree; every other PR is held for the human
#   AIP_REPO     repo root (default $PWD)
#   AIP_POLL     seconds between polls (default 25)
#   AIP_GRACE    minutes before an orchestrator window is force-reaped (default 720 —
#                loops in build-heavy repos legitimately run 4-8h+)
#   AIP_TOOLS    issue-to-pr's tools dir (default: the skills checkout's copy)
set +u
S="${AIP_STATE:?AIP_STATE must point to the queue state dir}"
REPO="${AIP_REPO:-$PWD}"
CONC="${AIP_CONC:-1}"
GATE="${AIP_GATE:-discover}"
POLL="${AIP_POLL:-25}"
MERGE="${AIP_MERGE:-on}"
GRACE_MIN="${AIP_GRACE:-720}"   # minutes before an orchestrator window is force-reaped
HARNESS="${AIP_HARNESS:-$([ -n "${CLAUDECODE:-}" ] && echo claude || echo opencode)}"
CRITICAL_LABELS='P0|P1|launch-blocker|regression|sev:critical|sev:major'
# Matched against the files the PR changed, whatever the queue predicted.
CRITICAL_FILES='(^|/)\.github/|(^|/)\.gitlab-ci|(^|/)\.circleci/|auth([^o]|$)|oauth|authori[sz]|security|secret|credential|migrat|release|deploy|\.lockb?$|-lock\.(json|ya?ml)$|(^|/)go\.sum$'
SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS="${AIP_TOOLS:-$HOME/Projects/skills/skills/issue-to-pr/tools}"

die() { echo "queue-runner: $*" >&2; exit 2; }
[ -f "$1" ] || die "usage: queue-runner.sh <queue.tsv>"
awk -F'\t' '$1 !~ /^[0-9]+$/ || $2 == "" { exit 1 }' "$1" \
  || die "every line of $1 needs an issue number, a tab and predicted paths"
MODEL_ARGS=()
RUN_ARGS="harness=$HARNESS"
if [ "$HARNESS" = opencode ]; then
  MODEL="${AIP_MODEL:-lunaroute/deepseek-4.1-flash-1214}"
  MODEL_ARGS=(--model "$MODEL")
  RUN_ARGS="$RUN_ARGS model=$MODEL"
elif [ -n "${AIP_MODEL:-}" ]; then
  die "AIP_MODEL is for the opencode harness only"
fi
[ -n "${AIP_REVIEW:-}" ] && RUN_ARGS="$RUN_ARGS review=$AIP_REVIEW"

RESULTS="$S/results.md"; REPORTS="$S/reports"; RUN="$S/running"
LOG="$S/queue-runner.log"; PROMPTS="$S/prompts"

mkdir -p "$REPORTS" "$RUN" "$PROMPTS"
S="$(cd "$S" && pwd)"
CONFIG="$S/workmux.yaml"
QUEUE="$S/queue.tsv"
[ "$1" -ef "$QUEUE" ] || cp "$1" "$QUEUE"
"$TOOLS/pane-config.sh" --harness "$HARNESS" ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --out "$CONFIG" \
  || die "no pane config for $RUN_ARGS"
cd "$REPO" || exit 1
[ -f "$RESULTS" ] || echo '| issue | verdict | pr | outcome |' > "$RESULTS"

IFS=$'\t' read -r REPO_NAME REPO_PERMISSION BASE < <(gh repo view --json nameWithOwner,viewerPermission,defaultBranchRef \
  --jq '[.nameWithOwner, .viewerPermission, .defaultBranchRef.name] | @tsv')
[ -n "$BASE" ] || die "cannot read the repository with gh repo view"

say() { echo "[$(date '+%m-%d %H:%M:%S')] $*" >> "$LOG"; }
# Keep the run's evidence. The queue goes on without it, but the log says so.
archive() { # issue verdict pr outcome [started overlap]
  local id
  if id=$(AIP_STATE="$S" AIP_REPO="$PWD" AIP_TOOLS="$TOOLS" AIP_HARNESS="$HARNESS" AIP_MODEL="${MODEL:-}" \
    AIP_REVIEW="${AIP_REVIEW:-}" AIP_GATE="$GATE" AIP_CONC="$CONC" AIP_MERGE="$MERGE" \
    bash "$SKILL_DIR/scripts/archive-run.sh" "$1" "$2" "$3" "$4" "${5:-}" "${6:-}" 2>>"$LOG"); then
    say "archived #$1 -> $S/runs/$id"
  else
    say "ARCHIVE-FAILED #$1"
  fi
}
processed() { grep -qE "^\| $1 \|" "$RESULTS" 2>/dev/null; }

# Print "<issue> <overlap count>" for the next issue, or nothing when none waits.
# Fails when the open PRs cannot be read: unknown files are not "no overlap".
# shortcut: gh lists at most 100 files per PR, use the REST files endpoint if PRs grow past that.
pick_next() {
  local f skip=" "
  gh pr list --state open --limit 200 --json files --jq '.[].files[].path' >"$S/busy" 2>>"$LOG" || return 1
  for f in "$RUN"/*.marker; do
    [ -e "$f" ] || break
    f=$(basename "$f" .marker)
    skip="$skip$f "
    awk -F'\t' -v n="$f" '$1 == n { gsub(/,/, "\n", $2); print $2 }' "$QUEUE" >>"$S/busy"
  done
  skip="$skip$(awk '$2 ~ /^[0-9]+$/ { printf "%s ", $2 }' "$RESULTS")"
  awk -F'\t' -v skip="$skip" '
    function clean(p) { gsub(/^ +| +$/, "", p); sub(/\/+$/, "", p); return p }
    FILENAME == ARGV[1] { b = clean($0); if (b != "") busy[b]; next }
    index(skip, " " $1 " ") { next }
    {
      hits = 0
      n = split($2, paths, ",")
      for (i = 1; i <= n; i++) {
        p = clean(paths[i])
        if (p == "") continue
        for (b in busy)
          if (b == p || index(b, p "/") == 1 || index(p, b "/") == 1) { hits++; break }
      }
      seen = seen " #" $1 "=" hits
      if (best == "" || hits < least) { best = $1; least = hits }
    }
    END { if (seen != "") print "overlaps:" seen >"/dev/stderr"; if (best != "") print best, least }' "$S/busy" "$QUEUE" 2>>"$LOG"
}

# Claude Code names its process "claude" or its version number.
claude_ready() {
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    tmux list-panes -a -F '#{pane_current_command} #{window_name}' \
      | awk -v h="$1" '$NF == h && $1 ~ /^(claude|[0-9]+\.[0-9]+\.[0-9]+)$/ { found = 1 } END { exit !found }' && return 0
    sleep 2
  done
  echo "no claude pane in window $1"
  return 1
}

pane_ready() {
  if [ "$HARNESS" = opencode ]; then "$TOOLS/pane-ready.sh" --target "$1" --agent Mp; else claude_ready "$1"; fi
}

# Bring origin and the local default branch up to date.
sync_base() {
  git fetch --prune origin >>"$LOG" 2>&1 || { say "cannot fetch origin"; return 1; }
  [ "$(git symbolic-ref --short HEAD 2>/dev/null)" = "$BASE" ] || return 0
  git merge --ff-only "origin/$BASE" >>"$LOG" 2>&1 || say "local $BASE did not fast-forward"
}

# Remove a merged PR's worktree, unless it holds work the merge does not.
remove_worktree() { # branch merged-head
  local tree changes
  tree=$(git worktree list --porcelain | awk -v b="branch refs/heads/$1" '/^worktree / { w = substr($0, 10) } $0 == b { print w }')
  [ -n "$tree" ] || return 0
  if changes=$(git -C "$tree" status --porcelain 2>>"$LOG") && [ -z "$changes" ] \
    && [ "$(git -C "$tree" rev-parse HEAD 2>>"$LOG")" = "$2" ]; then
    workmux rm -f "$1" >>"$LOG" 2>&1 || say "could not remove the worktree of $1"
  else
    say "kept the worktree of $1: it holds work that was not merged"
  fi
}

# Merge the issue's PR when every check holds. Sets OUTCOME to "merged" or
# "held: <reason>". A read that fails holds the PR.
finish_pr() { # issue verdict pr report
  local n=$1 pr=$3 info state draft branch head base fork closes reviewed found
  hold() { OUTCOME="held: $*"; }
  case "$2" in clean | converged) ;; *) hold "verdict $2"; return ;; esac
  [ "$MERGE" = on ] || { hold "merging is off"; return; }
  [ "$REPO_PERMISSION" = ADMIN ] || { hold "not an admin of $REPO_NAME"; return; }
  [ -n "$pr" ] || { hold "the report names no PR in $REPO_NAME"; return; }

  info=$(gh pr view "$pr" --json state,isDraft,headRefName,headRefOid,baseRefName,isCrossRepository,body \
    --jq "[.state, .isDraft, .headRefName, .headRefOid, .baseRefName, .isCrossRepository, (.body | test(\"\\\\bcloses #$n\\\\b\"; \"i\"))] | @tsv" 2>>"$LOG") \
    || { hold "cannot read the PR"; return; }
  IFS=$'\t' read -r state draft branch head base fork closes <<<"$info"
  case "$branch" in loop/*) ;; *) closes=false ;; esac
  [ "$closes $fork $base" = "true false $BASE" ] || { hold "the PR is not this loop's PR for #$n"; return; }

  if [ "$state" != MERGED ]; then
    [ "$state" = OPEN ] || { hold "the PR is $state"; return; }
    reviewed=$(awk -F'|' '/^## / { on = /^## Rounds/ } on && $2 ~ /^ *[0-9]+ *$/ { sha = $3 } END { gsub(/[` ]/, "", sha); print sha }' "$4")
    [[ "$reviewed" =~ ^[0-9a-f]{7,40}$ && "$head" == "$reviewed"* ]] \
      || { hold "the head is not the reviewed commit"; return; }

    found=$(gh issue view "$n" --json labels --jq '.labels[].name' 2>>"$LOG") || { hold "cannot read the issue labels"; return; }
    found=$(grep -ixE "$CRITICAL_LABELS" <<<"$found" | head -1)
    [ -z "$found" ] || { hold "critical label $found"; return; }
    found=$(gh api --paginate "repos/$REPO_NAME/pulls/$pr/files" --jq '.[] | .filename, (.previous_filename // empty)' 2>>"$LOG") \
      && [ -n "$found" ] || { hold "cannot read the changed files"; return; }
    found=$(grep -iE "$CRITICAL_FILES" <<<"$found" | head -1)
    [ -z "$found" ] || { hold "critical file $found"; return; }

    # The exit status also reports pending checks; the buckets say it all.
    found=$(gh pr checks "$pr" --json bucket --jq '.[].bucket' 2>>"$LOG")
    grep -qx pass <<<"$found" || { hold "no CI check passed"; return; }
    ! grep -qvxE 'pass|skipping' <<<"$found" || { hold "a CI check has not passed"; return; }

    if [ "$draft" = true ]; then
      gh pr ready "$pr" >>"$LOG" 2>&1 || { hold "gh pr ready failed"; return; }
    fi
    # --admin: the owner cannot approve their own PR, which the ruleset asks for.
    if ! gh pr merge "$pr" --squash --admin --match-head-commit "$head" >>"$LOG" 2>&1; then
      [ "$draft" = true ] && gh pr ready "$pr" --undo >>"$LOG" 2>&1
      hold "gh pr merge failed"
      return
    fi
  fi
  OUTCOME=merged
  remove_worktree "$branch" "$head"
  sync_base
}

dispatch_one() { # issue overlap
  local n=$1 h="qrun-issue-$1" started
  started=$(date +%s)
  workmux rm -f "$h" >>"$LOG" 2>&1
  git branch -D "qrun/issue-$n" >>"$LOG" 2>&1
  # Bash replacement, not sed: a gate like "a && b" must reach the prompt
  # verbatim (sed reads & as the match). The quotes keep & literal in bash 5.2+.
  local t
  t=$(cat "$SKILL_DIR/scripts/runner-prompt-template.md")
  t=${t//__N__/"$n"}
  t=${t//__STATE_DIR__/"$S"}
  t=${t//__RUN_ARGS__/"$RUN_ARGS"}
  t=${t//__GATE__/"$GATE"}
  printf '%s\n' "$t" > "$PROMPTS/$n.md"
  # A report from an earlier run would end this one at its first pause.
  rm -f "$REPORTS/$n.md"
  # -P starts opencode with --prompt, which lands the pane on Build (skills#69):
  # start the pane bare, wait for the agent, then send the prompt.
  sync_base
  if workmux add "qrun/issue-$n" -b --base "origin/$BASE" --config "$CONFIG" --name "$h" >>"$LOG" 2>&1 \
    && pane_ready "$h" >>"$LOG" 2>&1 \
    && workmux send "$h" "Read $PROMPTS/$n.md and follow it." >>"$LOG" 2>&1; then
    say "dispatched #$n -> $h ($RUN_ARGS, gate: $GATE)"
    echo "$started $2" > "$RUN/$n.marker"
    return 0
  fi
  say "DISPATCH-FAILED #$n"
  echo "| $n | DISPATCH-FAILED | - |" >> "$RESULTS"
  archive "$n" DISPATCH-FAILED "" "" "$started" "$2"
  return 1
}

collect_one() {
  local n=$1 h="qrun-issue-$1" rep="$REPORTS/$1.md" verdict pr started overlap
  workmux capture "$h" -n 2000 > "$REPORTS/$1.capture.txt" 2>>"$LOG"
  if [ -f "$rep" ]; then
    # Anchored: a "not ratified" verdict can mention "clean" further on.
    verdict=$(tr -d '*' <"$rep" | sed -nE 's/^[- ]*Verdict: *(clean|converged|capped-unrecovered|blocked)([^a-z-].*)?$/\1/p' | head -1)
    pr=$(tr -d '*' <"$rep" | sed -nE "s|^[- ]*PR:.*github\\.com/$REPO_NAME/pull/([0-9]+).*|\\1|p" | head -1)
  fi
  verdict="${verdict:-INCOMPLETE}"
  finish_pr "$n" "$verdict" "$pr" "$rep"
  echo "| $n | $verdict | ${pr:+PR #$pr} | $OUTCOME |" >> "$RESULTS"
  read -r started overlap <"$RUN/$n.marker"
  archive "$n" "$verdict" "$pr" "$OUTCOME" "$started" "$overlap"
  workmux rm -f "$h" >>"$LOG" 2>&1
  git branch -D "qrun/issue-$n" >>"$LOG" 2>&1
  rm -f "$RUN/$n.marker"
  say "collected #$n -> $verdict, $OUTCOME (done: $(grep -cE '^\| [0-9]+ \|' "$RESULTS"))"
}

# --- adopt live windows from a previous run ---
for p in $(workmux list 2>/dev/null | awk '$NF ~ /qrun-issue-/ {print $NF}'); do
  n=$(basename "$p" | sed 's/qrun-issue-//')
  if [ -n "$n" ] && ! processed "$n" && [ ! -e "$RUN/$n.marker" ]; then
    touch "$RUN/$n.marker"
    say "adopted live window #$n"
  fi
done

say "=== queue-runner start: $(grep -c . "$QUEUE") issues, conc $CONC, $RUN_ARGS, gate: $GATE ==="
sed 's/^/  queue: /' "$QUEUE" >>"$LOG"
while IFS=$'\t' read -r n _; do
  processed "$n" && say "skipped #$n: already in results.md"
done <"$QUEUE"

# Loop until the break below: windows still run after the last dispatch.
while :; do
  # reap
  for f in "$RUN"/*.marker; do
    [ -e "$f" ] || break
    n=$(basename "$f" .marker)
    # "done" is only the end of a turn: opencode reports it while the loop still
    # waits on a background shell. The report marks the end of the loop.
    if [ -f "$REPORTS/$n.md" ] && workmux wait "qrun-issue-$n" --timeout 1 >/dev/null 2>&1; then
      collect_one "$n"
    elif [ -n "$(find "$f" -mmin +$GRACE_MIN 2>/dev/null)" ]; then
      say "grace expired #$n (${GRACE_MIN}m) — force reaping"
      collect_one "$n"
    fi
  done
  live=$(find "$RUN" -name "*.marker" | grep -c .)
  # fill
  waiting=1
  while [ "$live" -lt "$CONC" ]; do
    if ! next=$(pick_next); then say "cannot read the open PRs; retrying"; break; fi
    if [ -z "$next" ]; then waiting=0; break; fi
    say "picked #${next% *} (overlap ${next#* })"
    if dispatch_one "${next% *}" "${next#* }"; then live=$((live+1)); fi
  done
  [ "$live" -eq 0 ] && [ "$waiting" -eq 0 ] && break
  sleep $POLL
done
say "=== queue-runner exit ==="
