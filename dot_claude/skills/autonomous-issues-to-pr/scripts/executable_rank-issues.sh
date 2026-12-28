#!/bin/bash
# rank-issues.sh — rank a repo's open GitHub issues by priority, then easiness.
# Usage: rank-issues.sh     (run from the repo root)
# Output: ranked TSV  tier <tab> ease <tab> number <tab> title <tab> labels
#   tier 0 = P0, launch-blocker, sev:critical; 1 = P1, regression, sev:major;
#   2 = P2; 3 = the rest. Excluded issues go to stderr.
# Mechanical only — the dispatcher curates on top (see SKILL.md).
set -eo pipefail

gh issue list --state open --limit 1000 --json number,title,labels \
| jq -r '.[] | "\(.number)\t\(.title)\t\([.labels[].name] | join(","))"' \
| awk -F'\t' '
{
  n=$1; t=tolower($2); l=$3; s=0
  tier=3
  if (l ~ /(^|,)P2(,|$)/) tier=2
  if (l ~ /(^|,)(P1|regression|sev:major)(,|$)/) tier=1
  if (l ~ /(^|,)(P0|launch-blocker|sev:critical)(,|$)/) tier=0
  # hard exclusions
  if (l ~ /meta:aggregate|meta:blocked|trim:t3|meta:needs-repro/) { skip(); next }
  if (t ~ /design|epic|roadmap|architecture|90-day|milestone|conformance|needs concrete repro/) { skip(); next }
  # positive
  if (l ~ /area:docs|area:hints/) s+=3
  if (t ~ /docs\(|hint|typo|spelling|help text|stale/) s+=2
  if (l ~ /bug/ && l ~ /P2/) s+=2
  if (t ~ /prints|reports|exits|refused|mismatch|wrong|missing|never runs|undocumented/) s+=1
  # negative
  if (t ~ /perf|performance|hang|race|deadlock|linear|rewrite|port|migrate|suite|pipeline|multi-day/) s-=3
  if (l ~ /enhancement/) s-=1
  if (n < 8000) s-=2; else if (n >= 10000) s+=1
  printf "%d\t%d\t%d\t%s\t%s\n", tier, s, n, $2, l
}
function skip() { printf "excluded #%d (tier %d): %s\n", n, tier, $2 > "/dev/stderr" }' \
| sort -t"$(printf '\t')" -k1,1n -k2,2nr -k3,3nr
