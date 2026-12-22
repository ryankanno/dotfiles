#!/usr/bin/env bash
# Tests for the managed global git ignore file, read the way git reads it:
# as core.excludesFile in a fresh repository.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IGNORE="$ROOT/dot_config/git/ignore"
PASS=0 FAIL=0
WS="$(mktemp -d "${TMPDIR:-/tmp}/git-global-ignore-test.XXXXXXXX")"
trap 'rm -rf "$WS"' EXIT

assert_eq() {
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else
    FAIL=$((FAIL + 1)); printf 'FAIL: %s\n  expected: %s\n  actual:   %s\n' "$3" "$2" "$1"
  fi
}

git init -q "$WS/repo"
status() { git -C "$WS/repo" -c core.excludesFile="$IGNORE" status --porcelain --untracked-files=all; }

echo "the opencode pane wrapper's worktree pin is not an untracked file"
mkdir -p "$WS/repo/.opencode"
printf '{}\n' >"$WS/repo/.opencode/opencode.json"
assert_eq "$(status)" "" "a dispatch leaves git status empty"

echo "a project file beside the pin still shows"
printf 'x\n' >"$WS/repo/opencode.json"
assert_eq "$(status)" "?? opencode.json" "only the root opencode.json is untracked"

echo
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 ]]
