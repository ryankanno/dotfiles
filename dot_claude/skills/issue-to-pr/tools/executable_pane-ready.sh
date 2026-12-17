#!/usr/bin/env bash
# Wait until an agent pane has finished starting, then report its status line.
# A pane started with --prompt comes up on opencode's Build agent and can show
# a free provider before the configured one (issue #69), so the orchestrator
# must see the expected agent and provider hold across consecutive reads before
# it sends the task.
set -euo pipefail

usage() {
  printf 'usage: pane-ready.sh --target <tmux-target|window> (--agent <label> | --layout <workmux-layout>) [--provider <label>] [--reads <n>] [--timeout <seconds>]\n' >&2
  exit 2
}

target="" agent="" provider="" layout="" explicit_agent=0 reads=2 timeout=60
while [[ $# -gt 0 ]]; do
  case "$1" in
    # The value guards keep a missing option value a usage error (exit 2)
    # rather than a set -u abort (exit 1).
    --target) [[ $# -ge 2 ]] || usage; target="$2"; shift 2 ;;
    --agent) [[ $# -ge 2 ]] || usage; agent="$2"; explicit_agent=1; shift 2 ;;
    --layout) [[ $# -ge 2 ]] || usage; layout="$2"; shift 2 ;;
    --provider) [[ $# -ge 2 ]] || usage; provider="$2"; shift 2 ;;
    --reads) [[ $# -ge 2 ]] || usage; reads="$2"; shift 2 ;;
    --timeout) [[ $# -ge 2 ]] || usage; timeout="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$target" ]] || usage
if [[ -n "$layout" ]]; then
  # The layout names the harness and the model the pane starts with; only an
  # opencode layout shows the status line this waits for.
  ((explicit_agent == 0)) || usage
  case "$layout" in
    *opencode-sp*) agent="Sp" ;;
    *opencode-mp*) agent="Mp" ;;
    *) usage ;;
  esac
  if [[ "$layout" == *ds41f* ]]; then provider="LunaRoute"; fi
fi
[[ -n "$agent" ]] || usage
[[ "$reads" =~ ^[1-9][0-9]*$ ]] || usage
[[ "$timeout" =~ ^[1-9][0-9]*$ ]] || usage

# A bare window name is resolved through the session that holds it, since the
# dispatcher scripts run outside tmux.
if [[ "$target" != *:* ]]; then
  resolved="$(tmux list-windows -a -F '#{session_name}:#{window_name}' 2>/dev/null | awk -v w="$target" '$0 ~ ":" w "$" { print; exit }')"
  if [[ -z "$resolved" ]]; then
    printf 'pane-ready: no tmux window named %s\n' "$target" >&2
    exit 1
  fi
  target="$resolved"
fi

# Print the first status line that starts with the agent label, and names the
# provider when one was given, after its leading spaces.
matched_line() { # capture
  local line
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "$line" == "$agent · "* ]] || continue
    [[ -z "$provider" || "$line" == *"$provider"* ]] || continue
    printf '%s\n' "$line"
    return 0
  done <<<"$1"
  return 1
}

held=0
capture=""
for ((poll = 1; poll <= timeout; poll++)); do
  capture="$(tmux capture-pane -p -t "$target" 2>/dev/null || true)"
  if line="$(matched_line "$capture")"; then
    held=$((held + 1))
    if ((held >= reads)); then
      printf '%s\n' "$line"
      exit 0
    fi
  else
    held=0
  fi
  sleep 1
done

printf 'pane-ready: %s did not settle on agent %s with provider %s within %ss\n' \
  "$target" "$agent" "${provider:-any}" "$timeout" >&2
printf 'pane-ready: last capture:\n%s\n' "$capture" >&2
exit 1
