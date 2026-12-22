#!/usr/bin/env bash
# Tests for the workmux opencode pane wrapper, run the way a layout pane runs
# it: from the worktree root, with an agent and a model. opencode is stubbed on
# PATH, since it is the external TUI the wrapper hands off to.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WRAPPER="$ROOT/scripts/workmux-agents/executable_opencode"
PASS=0 FAIL=0
SANDBOXES=()

trap '[[ ${#SANDBOXES[@]} -eq 0 ]] || rm -rf "${SANDBOXES[@]}"' EXIT
report() {
  echo
  echo "passed: $PASS  failed: $FAIL"
  [[ $FAIL -eq 0 ]]
}
assert_eq() {
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else
    FAIL=$((FAIL + 1)); printf 'FAIL: %s\n  expected: %s\n  actual:   %s\n' "$3" "$2" "$1"
  fi
}

new_sandbox() {
  WS="$(mktemp -d "${TMPDIR:-/tmp}/opencode-wrapper-test.XXXXXXXX")"
  SANDBOXES+=("$WS")
  mkdir -p "$WS/bin" "$WS/worktree"
  # One argument per line, so a test sees exactly what opencode received.
  cat >"$WS/bin/opencode" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$STUB_DIR/args"
STUB
  chmod +x "$WS/bin/opencode"
}
run_wrapper() {
  (cd "$WS/worktree" && PATH="$WS/bin:/usr/bin:/bin" STUB_DIR="$WS" sh "$WRAPPER" "$@") >"$WS/out.txt" 2>"$WS/err.txt"
  RC=$?
}

echo "the wrapper starts the full TUI, not opencode mini"
new_sandbox
run_wrapper sp lunaroute/deepseek-4.1-flash
assert_eq "$RC" 0 "exits 0"
assert_eq "$(cat "$WS/args")" "--standalone" "opencode gets only --standalone"

echo "the wrapper pins the agent and the model in the worktree"
assert_eq "$(cat "$WS/worktree/.opencode/opencode.json")" \
  '{"$schema": "https://opencode.ai/config.json", "default_agent": "sp", "model": "lunaroute/deepseek-4.1-flash"}' \
  "the pin names the agent and the model"

echo "extra arguments pass through to opencode"
new_sandbox
run_wrapper mp lunaroute/glm-5.3 --continue
assert_eq "$RC" 0 "exits 0"
assert_eq "$(cat "$WS/args")" "$(printf -- '--standalone\n--continue')" "extra arguments follow --standalone"

report
