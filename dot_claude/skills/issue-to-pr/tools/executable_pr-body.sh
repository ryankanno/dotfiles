#!/usr/bin/env bash
# The PR body writer for the loop: a gh source always closes its issue.
# The implementer writes prose; this tool appends the one line that makes
# GitHub close the issue, so an omitted line cannot leave it open.
#
# Interface in:  --type gh|md|html --locator <source locator>, the draft
#                body on stdin. For gh, the issue number is the digits at
#                the end of the locator (68, #68, owner/repo#68 or an
#                issue URL); a trailing slash, #fragment or ?query is
#                ignored.
# Interface out: the body on stdout. A gh body ends with the line
#                "Closes #<n>", added when absent; md and html bodies are
#                copied unchanged.
# Exit codes: 0 printed; 2 usage, or a gh locator without an issue number.
set -euo pipefail

usage() {
  printf 'usage: pr-body.sh --type gh|md|html --locator <locator> < body\n' >&2
  exit 2
}

type="" locator=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --type) [[ $# -ge 2 ]] || usage; type="$2"; shift 2 ;;
    --locator) [[ $# -ge 2 ]] || usage; locator="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$type" in gh|md|html) ;; *) usage ;; esac
[[ -n "$locator" ]] || usage

if [[ "$type" != gh ]]; then
  cat
  exit 0
fi
if [[ "$locator" == *\?* ]]; then locator="${locator%%\?*}"; fi
if [[ "$locator" == */ ]]; then locator="${locator%/}"; fi
if [[ ! "$locator" =~ (^|[#/])([0-9]+)(#.*)?$ ]]; then usage; fi
n=$((10#${BASH_REMATCH[2]}))
(( n >= 1 )) || usage

# Keep trailing newlines and the exact bytes of the draft: a sentinel
# survives the command substitution's newline stripping.
body="$(cat; printf x)"
body="${body%x}"
# A code span or fence that quotes the line does not close the issue:
# GitHub reads only a plain line, so drop fences and anchor at line start.
unfenced=$(awk 'BEGIN { fence = 0 } /^[[:space:]]*```/ { fence = !fence; next } !fence' <<<"$body")
if grep -Eqi "^[[:space:]]{0,3}Closes[[:space:]]+#${n}([^0-9]|\$)" <<<"$unfenced"; then
  printf '%s' "$body"
  exit 0
fi
printf '%s' "$body"
[[ -z "$body" || "$body" == *$'\n' ]] || printf '\n'
printf 'Closes #%d\n' "$n"
