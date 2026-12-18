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
# A code span, or a backtick or tilde fence, that quotes the line does
# not close the issue. Strip fences by character and length, then inline
# spans; GitHub reads only plain text.
unfenced=$(awk '
  BEGIN { fence_char = ""; fence_len = 0 }
  {
    if (match($0, /^[[:space:]]*(```+|~~~+)/)) {
      run = substr($0, RSTART, RLENGTH)
      sub(/^[[:space:]]*/, "", run)
      char = substr(run, 1, 1)
      len = length(run)
      if (fence_char == "") { fence_char = char; fence_len = len; next }
      if (char == fence_char && len >= fence_len) { fence_char = ""; fence_len = 0 }
      next
    }
    if (fence_char == "") print
  }' <<<"$body")
unfenced=$(sed -E 's/`[^`]*`//g' <<<"$unfenced")
fence_close=$(awk '
  BEGIN { fence_char = ""; fence_len = 0; fence_run = "" }
  {
    if (match($0, /^[[:space:]]*(```+|~~~+)/)) {
      run = substr($0, RSTART, RLENGTH)
      sub(/^[[:space:]]*/, "", run)
      char = substr(run, 1, 1)
      len = length(run)
      if (fence_char == "") { fence_char = char; fence_len = len; fence_run = run; next }
      if (char == fence_char && len >= fence_len) { fence_char = ""; fence_len = 0; next }
      next
    }
  }
  END { if (fence_char != "") print fence_run }
' <<<"$body")
if grep -Eqi "(^|[^[:alnum:]_])Closes[[:space:]]+#${n}([^0-9]|\$)" <<<"$unfenced"; then
  printf '%s' "$body"
  exit 0
fi
printf '%s' "$body"
[[ -z "$body" || "$body" == *$'\n' ]] || printf '\n'
[[ -n "$fence_close" ]] && printf '%s\n' "$fence_close"
printf 'Closes #%d\n' "$n"
