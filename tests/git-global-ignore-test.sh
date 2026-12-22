#!/usr/bin/env bash
# Tests for the managed global git ignore file, read the way git reads it:
# as core.excludesFile in a fresh repository.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IGNORE="$ROOT/dot_config/git/ignore"
PASS=0 FAIL=0
WS="$(mktemp -d "${TMPDIR:-/tmp}/git-global-ignore-test.XXXXXXXX")"
trap 'rm -rf "$WS"' EXIT

# The developer's own git config must not change what status prints.
export HOME="$WS/home" XDG_CONFIG_HOME="$WS/home/.config" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"

assert_eq() {
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else
    FAIL=$((FAIL + 1)); printf 'FAIL: %s\n  expected: %s\n  actual:   %s\n' "$3" "$2" "$1"
  fi
}

git init -q "$WS/repo"
status() {
  OUT="$(git -C "$WS/repo" -c core.excludesFile="$IGNORE" status --porcelain --untracked-files=all)"
  RC=$?
}

echo "the opencode pane wrapper's worktree pin is not an untracked file"
mkdir -p "$WS/repo/.opencode"
printf '{}\n' >"$WS/repo/.opencode/opencode.json"
status
assert_eq "$RC" 0 "git status succeeds"
assert_eq "$OUT" "" "a dispatch leaves git status empty"

echo "a project file beside the pin still shows"
printf 'x\n' >"$WS/repo/opencode.json"
status
assert_eq "$RC" 0 "git status succeeds"
assert_eq "$OUT" "?? opencode.json" "only the root opencode.json is untracked"

echo "a project's own .opencode agents stay committable"
rm "$WS/repo/opencode.json"
mkdir -p "$WS/repo/.opencode/agents"
printf 'x\n' >"$WS/repo/.opencode/agents/reviewer.md"
status
assert_eq "$RC" 0 "git status succeeds"
assert_eq "$OUT" "?? .opencode/agents/reviewer.md" "project agents still show"

echo
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 ]]
