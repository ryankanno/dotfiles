#!/bin/bash
# archive-run.sh — keep everything one issue's run produced, for later analysis.
# Writes $AIP_STATE/runs/<UTC start of the archive>-<issue>/ and appends the
# folder's run.json as one line to $AIP_STATE/runs.jsonl. Bash 3.2 safe.
# A part that cannot be saved is named in run.json's "missing" list.
#
# Usage: archive-run.sh <issue> <verdict> <pr or ""> <outcome> <started epoch or ""> <overlap or "">
# Environment: AIP_STATE, AIP_REPO, AIP_TOOLS, AIP_HARNESS (required);
#   AIP_MODEL, AIP_REVIEW, AIP_GATE, AIP_CONC, AIP_MERGE (recorded as given).
# Transcripts hold whatever the agents read, so the folder is private to the user.
umask 077
n=$1 verdict=$2 pr=$3 outcome=$4 started=$5 overlap=$6
S="${AIP_STATE:?}" REPO="${AIP_REPO:?}" TOOLS="${AIP_TOOLS:?}" HARNESS="${AIP_HARNESS:?}"
SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 1

now=$(date +%s)
mkdir -p "$S/runs" || exit 1
id="$(date -u +%Y%m%dT%H%M%SZ)-$n"
while ! mkdir "$S/runs/$id" 2>/dev/null; do
  # Two archives of one issue in the same second.
  [ -d "$S/runs/$id" ] || { echo "archive-run: cannot create $S/runs/$id" >&2; exit 1; }
  sleep 1
  id="$(date -u +%Y%m%dT%H%M%SZ)$RANDOM-$n"
done
D="$S/runs/$id"
mkdir "$D/sessions"
: >"$D/missing"
# A file as old as the run's start, for find -newer (GNU and BSD date differ).
: >"$D/started"
perl -e 'utime $ARGV[0], $ARGV[0], $ARGV[1]' "${started:-0}" "$D/started"
missing() { echo "$*" >>"$D/missing"; }
keep() { cp -R "$1" "$D/$2" || missing "$2"; }

keep "$S/prompts/$n.md" prompt.md
if [ "$verdict" != DISPATCH-FAILED ]; then
  keep "$S/reports/$n.md" report.md
  keep "$S/reports/$n.capture.txt" capture.txt
fi

name=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
branch="" changed=""
if [ -n "$pr" ]; then
  branch=$(gh pr view "$pr" --json headRefName --jq .headRefName) || missing "PR branch"
  changed=$(gh api --paginate "repos/$name/pulls/$pr/files" --jq '.[].filename') || missing "changed files"
  keep "$HOME/.cache/pr-loop/$name/pr-$pr" pr-loop
fi
# The highest round number: round-10 sorts before round-9 by name.
last=$(find "$D/pr-loop" -path '*/round-*/round.json' 2>/dev/null | sed -E 's|.*/round-([0-9]+)/.*|\1|' | sort -n | tail -1)
tokens=""
[ -z "$last" ] || tokens=$(jq '.cumulative_tokens // empty' "$D/pr-loop/round-$last/round.json")

# The coordinator's worktree, and the loop's: the PR's branch, or every loop of
# this time when no PR names it.
if [ -n "$branch" ]; then loop=$(tr / - <<<"$branch"); else loop='loop-.*'; fi
dirs="(qrun-issue-$n|$loop)"
if [ "$HARNESS" = opencode ]; then
  ids=$(opencode session list -n 200 --format json \
    | jq -r --arg d "/$dirs\$" --argjson t "${started:-0}" \
      '.[] | select((.directory | test($d)) and .updated >= $t * 1000) | .id') || missing "session list"
  for i in $ids; do
    opencode session export "$i" >"$D/sessions/$i.json" && [ -s "$D/sessions/$i.json" ] \
      || { rm -f "$D/sessions/$i.json"; missing "session $i"; }
  done
else
  # Claude Code names a project's folder after its path, with "-" for / and .
  for p in "$HOME"/.claude/projects/*--worktrees-*; do
    [[ "$p" =~ --worktrees-$dirs$ ]] || continue
    [ -n "$(find "$p" -name '*.jsonl' -newer "$D/started" | head -1)" ] || continue
    cp -R "$p" "$D/sessions/" || missing "session $(basename "$p")"
  done
fi
[ -n "$(ls "$D/sessions")" ] || grep -q '^session' "$D/missing" || [ "$verdict" = DISPATCH-FAILED ] || missing "sessions"

jq -nc \
  --arg id "$id" --argjson issue "$n" --arg verdict "$verdict" --arg outcome "$outcome" --arg pr "$pr" \
  --arg branch "$branch" --arg repo "$name" --arg started "$started" --argjson ended "$now" --arg overlap "$overlap" \
  --arg harness "$HARNESS" --arg model "${AIP_MODEL:-}" --arg review "${AIP_REVIEW:-}" --arg gate "${AIP_GATE:-}" \
  --arg conc "${AIP_CONC:-}" --arg merge "${AIP_MERGE:-}" \
  --arg predicted "$(awk -F'\t' -v n="$n" '$1 == n { print $2; exit }' "$S/queue.tsv")" --arg changed "$changed" \
  --arg rounds "$last" --arg tokens "$tokens" \
  --arg hv "$("$HARNESS" --version 2>/dev/null | head -1)" \
  --arg loopv "$(git -C "$TOOLS" rev-parse --short HEAD 2>/dev/null)" \
  --arg skillv "$(cat "$SKILL_DIR"/SKILL.md "$SKILL_DIR"/scripts/* 2>/dev/null | shasum | cut -c1-12)" \
  --rawfile missing "$D/missing" '
  def num: if . == "" then null else tonumber end;
  def lines(sep): split(sep) | map(select(. != ""));
  { id: $id, repo: $repo, issue: $issue, verdict: $verdict, outcome: $outcome, pr: ($pr | num), branch: $branch,
    started: ($started | num | if . then todate else null end), ended: ($ended | todate),
    minutes: (($started | num) as $s | if $s then (($ended - $s) / 60 | floor) else null end),
    rounds: ($rounds | num), reviewer_tokens: ($tokens | num), overlap: ($overlap | num),
    predicted: ($predicted | lines(",")), changed: ($changed | lines("\n")),
    harness: $harness, model: $model, review: $review, gate: $gate, concurrency: ($conc | num), merge: $merge,
    versions: { harness: $hv, issue_to_pr: $loopv, skill: $skillv },
    missing: ($missing | lines("\n")) }' >"$D/run.json" || exit 1
rm "$D/missing" "$D/started"
cat "$D/run.json" >>"$S/runs.jsonl"
echo "$id"
